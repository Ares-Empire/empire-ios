import CryptoKit
import CryptoTokenKit
import Foundation
import LocalAuthentication
import Security
import Testing
@testable import Arestia

@MainActor
struct TurnOffStoreTests {
    @Test(arguments: [HomeRoute.home, .remote])
    func a401WithoutStatusRetriesOnceAndKeepsTheKey(route: HomeRoute) async throws {
        let flat = try TurnOffFixture(route: route)
        defer { flat.finish() }
        try await flat.start()
        flat.transport.answer(TurnOffFixture.signed, status: 401)
        flat.transport.answer(TurnOffFixture.status, fails: true)

        flat.store.disarmAlarm()
        await flat.store.waitForCurrentCommands()

        #expect(flat.signedPosts == 2 && flat.signer.signs == 2)
        #expect(flat.signer.deletes == 0 && flat.store.turnOffKeyID == flat.keyID)
        #expect(flat.legacyBodies.isEmpty)
        #expect(flat.store.offer?.message == "Couldn't turn off. Try again.")
    }

    @Test(arguments: [HomeRoute.home, .remote], [false, true])
    func aMismatchDeletesOnlyWhenStatusCameFromHome(route: HomeRoute, otherKey: Bool) async throws {
        let flat = try TurnOffFixture(route: route)
        defer { flat.finish() }
        try await flat.start()
        flat.transport.answer(TurnOffFixture.signed, status: 401)
        flat.transport.answer(TurnOffFixture.status, body: TurnOffFixture.statusBody(
            otherKey ? String(repeating: "a1", count: 8) : nil
        ))

        flat.store.disarmAlarm()
        await flat.store.waitForCurrentCommands()

        #expect(flat.signedPosts == 1 && flat.legacyBodies.isEmpty)
        #expect(flat.store.turnOffNeedsSetup)
        #expect(flat.store.offer?.message == "Set up again at home")
        #expect(flat.signer.deletes == (route == .home ? 1 : 0))
        #expect(flat.store.turnOffKeyID == (route == .home ? nil : flat.keyID))
        let statusHost = flat.transport.sent.last { $0.url?.path() == "/api/alarm/turn-off/key" }?.url?.host()
        #expect(statusHost == (route == .home ? flat.flat.home : flat.flat.away))
    }

    @Test(arguments: [HomeRoute.home, .remote])
    func two401sWithTheSameKeyUseTheHomeFallbackOnly(route: HomeRoute) async throws {
        let flat = try TurnOffFixture(route: route)
        defer { flat.finish() }
        try await flat.start()
        flat.transport.answer(TurnOffFixture.signed, status: 401)
        flat.transport.answer(TurnOffFixture.status, body: TurnOffFixture.statusBody(flat.keyID.hex))
        let owner = OwnerCheckStub(flat.store, result: .confirmed)

        flat.store.disarmAlarm()
        await flat.store.waitForCurrentCommands()
        if route == .home { try #require(await eventually { flat.store.alarm?.state == .off }) }

        #expect(flat.signedPosts == 2 && flat.signer.signs == 2)
        #expect(owner.reasons.count == (route == .home ? 1 : 0))
        #expect(flat.legacyBodies.count == (route == .home ? 1 : 0))
        #expect(flat.signer.deletes == 0)
    }

    nonisolated enum FailedKeyPath: CaseIterable, Sendable {
        case missingChallenge, forbiddenChallenge, unavailableChallenge, offlineChallenge, challengeTimeout
        case wrongPin, badSignature, badResponse, forbiddenResponse, serverError, gatewayTimeout
        case lookupFailed, authenticationFailed
    }

    @Test(arguments: FailedKeyPath.allCases, [HomeRoute.home, .remote])
    func definiteKeyFailuresUseTheHomeFallbackOnly(failure: FailedKeyPath, route: HomeRoute) async throws {
        let flat = try TurnOffFixture(route: route)
        defer { flat.finish() }
        try await flat.start()
        switch failure {
        case .missingChallenge: flat.transport.answer(TurnOffFixture.challenge, status: 404)
        case .forbiddenChallenge: flat.transport.answer(TurnOffFixture.challenge, status: 403)
        case .unavailableChallenge: flat.transport.answer(TurnOffFixture.challenge, status: 503)
        case .offlineChallenge: flat.transport.answer(TurnOffFixture.challenge, fails: true)
        case .challengeTimeout: flat.transport.answer(TurnOffFixture.challenge, fails: true, failure: .timedOut)
        case .wrongPin: try flat.answerChallenge(wrongPin: true)
        case .badSignature: try flat.answerChallenge(badSignature: true)
        case .badResponse: flat.transport.answer(TurnOffFixture.signed, status: 400)
        case .forbiddenResponse: flat.transport.answer(TurnOffFixture.signed, status: 403)
        case .serverError: flat.transport.answer(TurnOffFixture.signed, status: 500)
        case .gatewayTimeout: flat.transport.answer(TurnOffFixture.signed, status: 504)
        case .lookupFailed: flat.signer.publicKeyError = .security(errSecInteractionNotAllowed)
        case .authenticationFailed: flat.signer.signError = .authenticationFailed
        }
        let owner = OwnerCheckStub(flat.store, result: .confirmed)
        flat.store.disarmAlarm()
        await flat.store.waitForCurrentCommands()
        if route == .home { try #require(await eventually { flat.store.alarm?.state == .off }) }

        #expect(owner.reasons.count == (route == .home ? 1 : 0))
        #expect(flat.legacyBodies.count == (route == .home ? 1 : 0))
        #expect(flat.signer.deletes == 0)
        if route == .remote {
            #expect(flat.store.offer?.message == (failure == .lookupFailed
                    ? AlarmWords.offNeedsHome() : "Couldn't turn off. Try again."))
        }
    }

    @Test(arguments: [HomeRoute.home, .remote], [URLError.Code.timedOut, .networkConnectionLost])
    func anUnansweredSignedPostRefreshesTheAlarmWithoutRepeatingIt(route: HomeRoute, error: URLError.Code) async throws {
        let flat = try TurnOffFixture(route: route)
        defer { flat.finish() }
        try await flat.start()
        let owner = OwnerCheckStub(flat.store, result: .confirmed)
        flat.transport.answer(TurnOffFixture.signed, fails: true, failure: error)

        flat.store.disarmAlarm()
        await flat.store.waitForCurrentCommands()
        try #require(await eventually { flat.flat.events.sent.count == 2 })
        flat.flat.events.send(.snapshot(devices: [], modes: [], alarm: .present(FlatAlarm(state: .off))))
        try #require(await eventually { flat.store.alarm?.state == .off && flat.store.activeRoute == route })

        #expect(flat.signedPosts == 1 && flat.legacyBodies.isEmpty && owner.reasons.isEmpty)
        #expect(flat.store.offer?.message == "No answer from the flat service. Check whether the alarm is off.")
    }

    @Test func fallbackShowsFlatdsSignedOnlyRefusal() async throws {
        let flat = try TurnOffFixture()
        defer { flat.finish() }
        try await flat.start()
        let message = "Turn off with the turn-off key"
        flat.transport.answer(TurnOffFixture.challenge, status: 404)
        flat.transport.answer(TurnOffFixture.legacy, status: 403, body: "403: \(message)")
        let owner = OwnerCheckStub(flat.store, result: .confirmed)

        flat.store.disarmAlarm()
        try #require(await eventually { flat.store.offer?.message == message })
        #expect(flat.legacyBodies.count == 1 && owner.reasons.count == 1)
        #expect(flat.store.alarm?.state == .armed)
    }

    @Test(arguments: [HomeRoute.home, .remote], [false, true])
    func cancellingLocallyEndsTheTapSilently(route: HomeRoute, duringLookup: Bool) async throws {
        let flat = try TurnOffFixture(route: route)
        defer { flat.finish() }
        try await flat.start()
        if duringLookup { flat.signer.publicKeyError = .cancelled } else { flat.signer.signError = .cancelled }
        let owner = OwnerCheckStub(flat.store, result: .confirmed)

        flat.store.disarmAlarm()
        await flat.store.waitForCurrentCommands()

        #expect(flat.signer.signs == (duringLookup ? 0 : 1))
        #expect(flat.signedPosts == 0 && flat.legacyBodies.isEmpty && owner.reasons.isEmpty)
        #expect(flat.store.offer == nil)
    }

    @Test(arguments: [HomeRoute.home, .remote])
    func cancelWhileArmingUsesTheKeyOnlyOnTheRemoteRoute(route: HomeRoute) async throws {
        let flat = try TurnOffFixture(route: route, exiting: true)
        defer { flat.finish() }
        try await flat.start()
        let owner = OwnerCheckStub(flat.store, result: .confirmed)

        flat.store.disarmAlarm()
        try #require(await eventually { flat.store.alarm?.state == .off })

        #expect(owner.reasons.isEmpty)
        #expect(flat.signer.signs == (route == .home ? 0 : 1))
        #expect(flat.signedPosts == (route == .home ? 0 : 1))
        if route == .home {
            #expect(flat.legacyBodies.first?["from"] as? String == "exiting")
        } else {
            #expect(flat.legacyBodies.isEmpty)
        }
    }

    @Test func theLiveAlarmMustStillMatchAfterSigning() async throws {
        let flat = try TurnOffFixture()
        let signing = AsyncStep()
        defer { signing.release(); flat.finish() }
        try await flat.start()
        flat.signer.beforeSign = signing

        flat.store.disarmAlarm()
        try #require(await eventually { signing.entered })
        let changed = try TurnOffFixture.alarm(state: "armed", since: "2026-01-01T00:00:00.654461Z")
        flat.flat.events.send(.alarm(changed))
        try #require(await eventually { flat.store.alarm == changed })
        signing.release()
        await flat.store.waitForCurrentCommands()

        #expect(flat.signer.signs == 1)
        #expect(flat.signedPosts == 0 && flat.legacyBodies.isEmpty)
        #expect(flat.store.offer?.message == AlarmWords.disarmHeld(.changed))
    }

    @Test func aStatusFromBeforeSetupCannotDeleteTheNewlyConfirmedCandidate() async throws {
        let flat = try TurnOffFixture()
        let stale = AsyncStep()
        defer { stale.release(); flat.finish() }
        flat.transport.answer(TurnOffFixture.status, body: TurnOffFixture.statusBody(nil),
                              beforeReply: { await stale.wait() })
        try await flat.start(confirmed: false, waitingForCommands: false)
        try #require(await eventually { stale.entered })
        flat.transport.answer(TurnOffFixture.status, body: TurnOffFixture.statusBody(nil))
        flat.transport.answer(TurnOffFixture.enrol, body: TurnOffFixture.statusBody(flat.keyID.hex))

        #expect(await flat.store.setupTurnOffKey(code: TurnOffFixture.code) == nil)
        stale.release()
        await flat.store.waitForCurrentCommands()

        #expect(flat.signer.deletes == 0 && flat.store.turnOffKeyID == flat.keyID)
        #expect(!flat.store.turnOffNeedsSetup)
    }

    @Test func the401StatusCannotApplyAfterForget() async throws {
        let flat = try TurnOffFixture()
        let stale = AsyncStep()
        defer { stale.release(); flat.finish() }
        try await flat.start()
        flat.transport.answer(TurnOffFixture.signed, status: 401)
        flat.transport.answer(TurnOffFixture.status, body: TurnOffFixture.statusBody(nil),
                              beforeReply: { await stale.wait() })
        flat.store.disarmAlarm()
        try #require(await eventually { stale.entered })
        flat.store.forgetTurnOffKey()
        stale.release()
        await flat.store.waitForCurrentCommands()

        #expect(flat.signer.deletes == 1 && flat.signedPosts == 1)
        #expect(!flat.store.turnOffNeedsSetup && flat.store.offer == nil)
    }

    @Test func setupReconcilesALostEnrolReplyByKeyID() async throws {
        let flat = try TurnOffFixture()
        defer { flat.finish() }
        try await flat.start(confirmed: false)
        let transport = flat.transport
        let enrolled = flat.keyID.hex
        transport.answer(TurnOffFixture.status, body: TurnOffFixture.statusBody(nil))
        transport.answer(TurnOffFixture.enrol, fails: true, failure: .networkConnectionLost, beforeReply: {
            transport.answer(TurnOffFixture.status, body: TurnOffFixture.statusBody(enrolled))
        })

        #expect(await flat.store.setupTurnOffKey(code: TurnOffFixture.code) == nil)
        #expect(flat.store.turnOffKeyID == flat.keyID && flat.signer.deletes == 0)
        #expect(flat.signer.signs == 1 && flat.enrolPosts == 1)
    }

    @Test(arguments: [401, 403, 500])
    func setupErrorsUseTheHTTPStatus(status: Int) async throws {
        let flat = try TurnOffFixture()
        defer { flat.finish() }
        try await flat.start(confirmed: false)
        flat.transport.answer(TurnOffFixture.enrol, status: status, body: ["error": "A different server sentence"])
        let expected: AlarmTurnOffSetup = status == 401 ? .wrongCode : status == 403 ? .homeRequired : .failed
        #expect(await flat.store.setupTurnOffKey(code: TurnOffFixture.code) == expected)
    }

    @Test(arguments: [false, true])
    func setupReplacesAnUnusableCandidate(publicKeyFails: Bool) async throws {
        let flat = try TurnOffFixture()
        defer { flat.finish() }
        try await flat.start(confirmed: false)
        if publicKeyFails { flat.signer.publicKeyError = .unavailable } else { flat.signer.signError = .unavailable }
        let replacement = flat.signer.replacementID
        flat.transport.answer(TurnOffFixture.enrol, body: TurnOffFixture.statusBody(replacement.hex))

        #expect(await flat.store.setupTurnOffKey(code: TurnOffFixture.code) == nil)
        #expect(flat.signer.deletes == 1 && flat.signer.creates == 1)
        #expect(flat.store.turnOffKeyID == replacement && flat.enrolPosts == 1)
    }

    @Test func keyErrorsDistinguishCancellationByDomainAndCode() {
        #expect(TurnOffKeyError.failure(domain: NSOSStatusErrorDomain, code: Int(errSecUserCanceled)) == .cancelled)
        #expect(TurnOffKeyError.failure(domain: NSOSStatusErrorDomain, code: Int(errSecAuthFailed)) == .authenticationFailed)
        for code in [LAError.Code.userCancel, .appCancel, .systemCancel] {
            #expect(TurnOffKeyError.failure(domain: LAError.errorDomain, code: code.rawValue) == .cancelled)
        }
        #expect(TurnOffKeyError.failure(domain: LAError.errorDomain, code: LAError.Code.authenticationFailed.rawValue)
                == .authenticationFailed)
        #expect(TurnOffKeyError.failure(domain: LAError.errorDomain, code: Int(errSecUserCanceled)) == .unavailable)
        #expect(TurnOffKeyError.failure(domain: "example.test", code: LAError.Code.appCancel.rawValue) == .unavailable)
        #expect(TurnOffKeyError.failure(domain: TKError.errorDomain, code: TKError.Code.canceledByUser.rawValue)
                == .cancelled)
        #expect(TurnOffKeyError.failure(domain: TKError.errorDomain, code: TKError.Code.authenticationFailed.rawValue)
                == .authenticationFailed)
        #expect(TurnOffKeyError.failure(domain: TKError.errorDomain, code: TKError.Code.authenticationNeeded.rawValue)
                == .unavailable)
    }

    @Test func setupNormalizesSeparatorsBeforeTheEightCharacterLimit() {
        #expect(AlarmTurnOffSetup.code(" abcd-ef gh 9 ") == TurnOffFixture.code)
    }
}

@MainActor
private struct TurnOffFixture {
    static let challenge = "POST /api/alarm/turn-off/challenge"
    static let signed = "POST /api/alarm/turn-off"
    nonisolated static let status = "GET /api/alarm/turn-off/key"
    static let enrol = "POST /api/alarm/turn-off/key"
    static let legacy = "POST /api/alarm/disarm"
    static let code = "ABCD" + "EFGH"
    private static let since = "2026-01-01T00:00:00.654460Z"

    let flat: AlarmStoreFixture
    let signer: TurnOffTestSigner
    let keyID: TurnOffKeyID
    private let identity: P256.Signing.PrivateKey
    private let armed: FlatAlarm
    private let exiting: Bool

    init(route: HomeRoute = .home, exiting: Bool = false) throws {
        let signer = TurnOffTestSigner()
        let identity = P256.Signing.PrivateKey()
        self.signer = signer
        self.identity = identity
        self.exiting = exiting
        armed = try Self.alarm(state: exiting ? "exiting" : "armed", since: Self.since)
        let publicKey = try signer.publicKey()
        keyID = TurnOffKeyID(spki: try #require(publicKey))
        let digest = SHA256.hash(data: identity.publicKey.derRepresentation)
        let pin = try #require(FlatdPin(digest.map { String(format: "%02x", $0) }.joined()))
        flat = try AlarmStoreFixture(route: route, pin: pin, turnOffSigner: signer)
        try answerChallenge()
        transport.answer(Self.signed, body: ["state": "off"])
        transport.answer(Self.legacy, body: ["state": "off"])
    }

    var store: FlatStore { flat.store }
    var transport: FakeTransport { flat.transport }
    var signedPosts: Int { transport.bodies(for: Self.signed).count }
    var enrolPosts: Int { transport.bodies(for: Self.enrol).count }
    var legacyBodies: [[String: Any]] { transport.bodies(for: Self.legacy) }

    func start(confirmed: Bool = true, waitingForCommands: Bool = true) async throws {
        if confirmed {
            let id = try #require(store.pairingID)
            UserDefaults.standard.set(keyID.hex, forKey: "TurnOffKey.\(id)")
        }
        try await flat.start(with: armed)
        if waitingForCommands { await store.waitForCurrentCommands() }
    }

    func finish() {
        store.forgetTurnOffKey()
        store.retire()
    }

    func answerChallenge(wrongPin: Bool = false, badSignature: Bool = false) throws {
        func wire(_ number: UInt64) -> Data {
            withUnsafeBytes(of: number.bigEndian) { Data($0) }
        }
        let key = wrongPin ? P256.Signing.PrivateKey() : identity
        let since = try #require(armed.sinceMicroseconds)
        // The expiry is in the past on the phone. The fake flatd decides whether to accept the nonce.
        var bytes = Data([1])
        bytes.append(Data(repeating: 0x42, count: 32))
        bytes.append(exiting ? 1 : 2)
        bytes.append(wire(since))
        bytes.append(contentsOf: [0, 0, 0, 1])
        bytes.append(wire(since))
        var signature = try key.signature(for: TurnOffChallenge.challengeSignedBytes(bytes)).rawRepresentation
        if badSignature { signature[signature.startIndex] ^= 1 }
        transport.answer(Self.challenge, body: [
            "challenge": TurnOffChallenge.base64URL(bytes + signature),
            "flatd_spki": key.publicKey.derRepresentation.base64EncodedString(),
            "alarm": ["state": exiting ? "exiting" : "armed", "since": Self.since],
        ])
    }

    static func alarm(state: String, since: String) throws -> FlatAlarm {
        try JSONDecoder().decode(FlatAlarm.self, from: JSONEncoder().encode(["state": state, "since": since]))
    }

    nonisolated static func statusBody(_ id: String?) -> [String: Any] {
        ["enrolled": id != nil, "key_id": id.map { $0 as Any } ?? NSNull(), "generation": 1]
    }
}

@MainActor
private final class TurnOffTestSigner: AlarmTurnOffKey {
    private var key: P256.Signing.PrivateKey? = P256.Signing.PrivateKey()
    private let replacement = P256.Signing.PrivateKey()
    var beforeSign: AsyncStep?
    var signError: TurnOffKeyError?
    var publicKeyError: TurnOffKeyError?
    private(set) var signs = 0
    private(set) var deletes = 0
    private(set) var creates = 0

    var replacementID: TurnOffKeyID { TurnOffKeyID(spki: replacement.publicKey.derRepresentation) }

    func publicKey() throws -> Data? {
        if let publicKeyError { throw publicKeyError }
        return key?.publicKey.derRepresentation
    }

    func create() throws -> Data {
        creates += 1
        key = replacement
        return replacement.publicKey.derRepresentation
    }

    func sign(_ message: Data, reason: String) async throws -> Data {
        signs += 1
        if let signError { throw signError }
        let key = try #require(key)
        await beforeSign?.wait()
        return try key.signature(for: message).rawRepresentation
    }

    func delete() throws {
        deletes += 1
        key = nil
        signError = nil
        publicKeyError = nil
    }

    func allows(_ url: URL) -> Bool { true }
}
