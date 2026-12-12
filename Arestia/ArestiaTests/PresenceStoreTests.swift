import CryptoKit
import Foundation
import os
import Testing
@testable import Arestia

nonisolated private final class TestPresenceKey: PresenceKey {
    let signer = P256.Signing.PrivateKey()
    private let present = OSAllocatedUnfairLock(initialState: false)
    var spki: Data { signer.publicKey.derRepresentation }
    var id: String { FlatKeyID(spki: spki).hex }
    func publicKey() -> Data? { present.withLock { $0 ? spki : nil } }
    func create() -> Data { present.withLock { $0 = true }; return spki }
    func delete() { present.withLock { $0 = false } }
    func sign(_ message: Data) throws -> Data {
        guard publicKey() != nil else { throw FlatdError.notPaired }
        return try signer.signature(for: message).rawRepresentation
    }
}

private final class TestPicker: PresenceAccessories {
    var changed: ((Set<UUID>, UUID?) -> Void)?
    var presentations = 0
    var removed = false
    func activate(_ changed: @escaping (Set<UUID>, UUID?) -> Void) { self.changed = changed }
    func pick() { presentations += 1 }
    func remove(except saved: UUID?) { removed = saved == nil }
}

@MainActor
private struct PresenceFixture {
    let flat: AlarmStoreFixture
    let picker = TestPicker()
    let first = TestPresenceKey()
    let second = TestPresenceKey()
    let controller: PresenceController
    let vault: PresenceVault
    let spki = P256.Signing.PrivateKey().publicKey.derRepresentation
    let code = String(repeating: "A", count: 8)
    let enrol = "POST /api/presence/key"
    let read = "GET /api/presence"

    init(route: HomeRoute = .home, owner: OwnerCheck = .confirmed) throws {
        let pin = try #require(FlatdPin(SHA256.hash(data: spki).map { String(format: "%02x", $0) }.joined()))
        flat = try AlarmStoreFixture(route: route, pin: pin)
        vault = PresenceVault(storage: MemoryKeys()) { [first, second] in $0 ? first : second }
        controller = PresenceController(connection: flat.store.connection, vault: { [vault] _ in vault },
                                        makePicker: { [picker] in picker }, authenticate: { owner })
    }

    func start() async throws {
        try await flat.start(with: .off)
        controller.update(store: flat.store, active: true)
    }

    func accept(_ key: TestPresenceKey, identity: Data? = nil) {
        flat.transport.answer(enrol, status: 201, body: [
            "key_id": key.id, "label": "Phone", "flatd_spki": (identity ?? spki).base64EncodedString(),
        ])
    }

    func list(_ keys: [TestPresenceKey], status: Int = 200) {
        flat.transport.answer(read, status: status, body: [
            "flatd_spki": spki.base64EncodedString(), "board": ["status": "healthy"],
            "keys": keys.map { ["id": $0.id, "state": "here", "since": "2026-01-01T10:00:00Z"] },
        ] as [String: Any])
    }
}

@MainActor @Suite(.serialized)
struct PresenceStoreTests {
    @Test(arguments: [true, false])
    func lostOrDuplicateReply(lost: Bool) async throws {
        let f = try PresenceFixture()
        defer { f.flat.store.retire() }
        try await f.start()
        f.list([f.first])
        let storage = f.vault.storage
        let key = f.first
        f.flat.transport.answer(f.enrol, status: 409, body: ["error": "already enrolled", "key_id": key.id],
                                fails: lost, beforeReply: {
            #expect(key.publicKey() != nil)
            #expect((try? storage.read())?.contains(key.id) == true)
        })
        #expect(await f.controller.setup(code: f.code) == nil)
        #expect(f.picker.presentations == 1)
        #expect(f.controller.row == .pair)
        #expect(f.controller.fingerprint == String(f.first.id.prefix(8)))
        let posted = f.flat.transport.bodies(for: f.enrol)
        #expect(posted.count == 1)
        let proof = try #require(posted.first?["proof"] as? String)
        #expect(!proof.contains("="))
        let raw = try #require(TurnOffChallenge.decodeBase64URL(proof))
        let signature = try P256.Signing.ECDSASignature(rawRepresentation: raw)
        let bytes = PresenceProtocol.enrolment(pin: try #require(f.flat.store.pin),
                                                id: FlatKeyID(spki: key.spki), code: f.code)
        #expect(key.signer.publicKey.isValidSignature(signature, for: bytes))
    }

    @Test func ownerAndHomeRequired() async throws {
        let cancelled = try PresenceFixture(owner: .cancelled)
        defer { cancelled.flat.store.retire() }
        try await cancelled.start()
        #expect(await cancelled.controller.setup(code: cancelled.code) == .cancelled)
        #expect(cancelled.first.publicKey() == nil)
        #expect(cancelled.flat.posts.isEmpty)
        let away = try PresenceFixture(route: .remote)
        defer { away.flat.store.retire() }
        try await away.start()
        #expect(away.controller.row == .homeRequired)
        #expect(await away.controller.setup(code: away.code) == .homeRequired)
        #expect(away.first.publicKey() == nil && away.flat.posts.isEmpty)
    }

    @Test func onlyAConfirmedReplacementSwapsSlots() async throws {
        let f = try PresenceFixture()
        defer { f.flat.store.retire() }
        try await f.start()
        #expect(f.controller.line == nil)
        f.accept(f.first)
        #expect(await f.controller.setup(code: f.code) == nil)
        let board = UUID()
        f.picker.changed?([board], board)
        #expect(f.controller.row == .on)
        let old = try f.vault.load(revision: UUID())
        for (status, error, expected) in [(403, "setup code invalid", AlarmTurnOffSetup.wrongCode),
                                          (403, "Home route required", .homeRequired),
                                          (409, "registry full", .failed), (503, "failed", .failed)] {
            f.flat.transport.answer(f.enrol, status: status, body: ["error": error])
            #expect(await f.controller.setup(code: f.code) == expected)
            let after = try f.vault.load(revision: old.revision)
            #expect(after.active == old.active && after.accessory == board)
            #expect(after.candidateID == f.second.id)
            #expect(f.first.publicKey() != nil && f.second.publicKey() != nil)
        }
        f.accept(f.second, identity: f.first.spki)
        #expect(await f.controller.setup(code: f.code) == .failed)
        #expect(f.first.publicKey() != nil && f.second.publicKey() != nil)
        f.accept(f.second)
        #expect(await f.controller.setup(code: f.code) == nil)
        #expect(f.first.publicKey() == nil && f.second.publicKey() != nil)
        #expect(f.controller.fingerprint == String(f.second.id.prefix(8)))
        #expect(f.controller.row == .on)
        f.picker.changed?([], nil)
        #expect(f.controller.row == .pair)
    }

    @Test func missingRequiresPinnedHomeAndDoesNotDelete() async throws {
        let f = try PresenceFixture()
        defer { f.flat.store.retire() }
        try await f.start()
        f.accept(f.first)
        #expect(await f.controller.setup(code: f.code) == nil)
        let board = UUID()
        f.picker.changed?([board], board)
        f.list([f.first])
        f.controller.refresh()
        try #require(await eventually { if case .here = f.controller.line { true } else { false } })
        f.list([], status: 403)
        f.controller.refresh()
        try #require(await eventually { f.controller.line == .connecting })
        #expect(f.controller.row == .on)
        f.list([])
        f.controller.refresh()
        try #require(await eventually { f.controller.row == .missing })
        #expect(f.controller.line == .missing)
        #expect(f.first.publicKey() != nil)
        f.controller.update(store: f.flat.store, active: false)
        let count = f.flat.transport.sent.count
        f.controller.received(.verified(.now))
        f.controller.refresh()
        #expect(f.flat.transport.sent.count == count)
        #expect(f.controller.row == .missing)
        #expect(f.first.publicKey() != nil)
        _ = f.controller.beginForget(pairing: f.flat.store.pairingID)
        f.controller.endForget(success: true)
    }

    @Test func forgetClearsBothSlotsAndRejectsLatePickerEvents() async throws {
        let f = try PresenceFixture()
        defer { f.flat.store.retire() }
        try await f.start()
        f.accept(f.first)
        #expect(await f.controller.setup(code: f.code) == nil)
        let board = UUID()
        f.picker.changed?([board], board)
        f.flat.transport.answer(f.enrol, status: 403, body: ["error": "setup code invalid"])
        #expect(await f.controller.setup(code: f.code) == .wrongCode)
        f.controller.received(.stopped(.failures))
        let (session, _, _, _) = Flat.session(connection: f.flat.store.connection)
        session.presence = f.controller
        #expect(await session.forget())
        #expect(f.picker.removed)
        f.picker.changed?([board], board)
        #expect(f.controller.line == nil && f.controller.row == .notSetUp)
        #expect(f.first.publicKey() == nil && f.second.publicKey() == nil)
        #expect(try f.vault.storage.read() == nil)
        #expect(UserDefaults.standard.object(forKey: "Presence.\(Flat.id).stop") == nil)
        #expect(f.flat.store.connection.pairing == nil)
        session.end()
    }

    @Test func refusedForgetKeepsTheWorkingKeyAndPicker() async throws {
        let f = try PresenceFixture()
        defer { f.flat.store.retire() }
        try await f.start()
        f.accept(f.first)
        #expect(await f.controller.setup(code: f.code) == nil)
        let board = UUID()
        f.picker.changed?([board], board)
        let connection = f.flat.store.connection
        let keys = try #require(connection.keychain as? MemoryKeys)
        let (session, _, _, _) = Flat.session(connection: connection)
        session.presence = f.controller
        keys.failsToDelete = true
        #expect(await !session.forget())
        #expect(f.first.publicKey() != nil && f.controller.row == .on)
        #expect(!f.picker.removed)
        f.picker.changed?([], nil)
        #expect(f.controller.row == .pair)
        session.end()
    }

    @Test func interruptedCandidateRecoversOnANewLaunch() async throws {
        let f = try PresenceFixture()
        defer { f.flat.store.retire() }
        try await f.start()
        f.flat.transport.answer(f.enrol, fails: true)
        f.list([], status: 503)
        #expect(await f.controller.setup(code: f.code) == .failed)
        let restored = PresenceController(connection: f.flat.store.connection, vault: { _ in f.vault },
                                          makePicker: { f.picker })
        f.list([f.first])
        restored.update(store: f.flat.store, active: true)
        try #require(await eventually { restored.row == .pair })
        #expect(f.flat.transport.bodies(for: f.enrol).count == 1)
        #expect(f.picker.presentations == 0)
    }

    @Test func remoteCannotChangeAnEnrolledRecord() async throws {
        let f = try PresenceFixture(route: .remote)
        defer { f.flat.store.retire() }
        let pairing = try #require(f.flat.store.connection.pairing)
        var record = PresenceRecord(revision: pairing.revision)
        _ = try f.vault.candidate(&record)
        try f.vault.confirm(&record, id: f.first.id, flatd: f.spki, pin: pairing.pin)
        record.accessory = UUID()
        try f.vault.save(record)
        f.list([])
        try await f.start()
        f.controller.refresh()
        #expect(await f.controller.setup(code: f.code) == .homeRequired)
        #expect(f.controller.row == .on)
        #expect(f.first.publicKey() != nil)
        #expect(!f.flat.transport.sent.contains { $0.url?.path().hasPrefix("/api/presence") == true })
    }

    @Test func removingTheSelectedBoardDoesNotAdoptTheOtherOneOnRelaunch() async throws {
        let f = try PresenceFixture()
        defer { f.flat.store.retire() }
        try await f.start()
        f.accept(f.first)
        #expect(await f.controller.setup(code: f.code) == nil)
        let board = UUID(), other = UUID()
        f.picker.changed?([other], nil)
        #expect(f.controller.row == .pair)
        f.picker.changed?([other, board], board)
        #expect(f.controller.row == .on && f.controller.extraBoards)
        f.picker.changed?([other], nil)
        #expect(f.controller.row == .pair)
        let restored = PresenceController(connection: f.flat.store.connection, vault: { _ in f.vault },
                                          makePicker: { f.picker })
        restored.launch()
        f.picker.changed?([other], nil)
        #expect(restored.row == .pair)
        restored.pair()
        f.picker.changed?([other], other)
        #expect(restored.row == .on)
    }

    @Test func accessoryChoice() {
        let saved = UUID(), other = UUID()
        #expect(PresenceController.selection(saved: nil, ids: [saved, other], added: nil) == nil)
        #expect(PresenceController.selection(saved: saved, ids: [saved, other], added: nil) == saved)
        #expect(PresenceController.selection(saved: saved, ids: [saved, other], added: other) == saved)
        #expect(PresenceController.selection(saved: saved, ids: [other], added: nil) == nil)
        #expect(PresenceController.selection(saved: nil, ids: [saved, other], added: other) == other)
    }
}

extension LiveFlatdTests {
    @Test func presenceOverPinnedTLS() async throws {
        struct Grant: Decodable { let code: String }
        let pairing = FlatdPairing(baseURL: base, token: code.token, pin: code.pin)
        let connection = Flat.connection(linked: false)
        try connection.save(pairing)
        let client = liveClient(pairing).gated(by: connection)
        let api = PresenceHome(client: client)
        let (body, response) = try await client.homeResponse("fake/presence-grant", body: Data())
        try #require(response.statusCode == 200)
        let grant = try JSONDecoder().decode(Grant.self, from: body)
        let key = TestPresenceKey()
        let flatd = try await api.enrol(code: grant.code, spki: key.create(), signer: key)
        #expect(code.pin.matches(spki: flatd))
        let listed = try await api.read()
        #expect(listed.keys.contains(where: { $0.id == key.id && $0.state == "not here" }))
        _ = try await client.homeResponse("fake/presence?state=here&id=\(key.id)", body: Data())
        let updated = try await api.read()
        #expect(updated.keys.contains(where: { $0.id == key.id && $0.state == "here" }))
    }
}
