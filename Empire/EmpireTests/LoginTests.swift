import Foundation
import Testing
@testable import Empire

@MainActor
struct LoginTests {
    @Test func loginUsesPocketBaseBodyAndSecureStorage() async throws {
        let storage = MemoryTokenStorage()
        let transport = FakeTransport(data: authResponse())
        let session = EmpireSession(app: .empire, storage: storage, client: EmpireAuthClient(transport: transport))
        await session.login(email: "fictional@example.invalid", password: "fictional-password")
        let request = try #require(transport.requests.first)
        #expect(request.url?.path == "/api/collections/users/auth-with-password")
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        let body = try JSONDecoder().decode([String: String].self, from: #require(request.httpBody))
        #expect(body == ["identity": "fictional@example.invalid", "password": "fictional-password"])
        #expect(session.token == "fictional-token")
        #expect(storage.token == "fictional-token")
        #expect(session.error == nil)
    }

    @Test func restoreRenewsWithRawAuthorizationHeader() async throws {
        let storage = MemoryTokenStorage(token: "old-fictional-token")
        let transport = FakeTransport(data: authResponse())
        let session = EmpireSession(app: .empire, storage: storage, client: EmpireAuthClient(transport: transport))
        await session.restore()
        let request = try #require(transport.requests.first)
        #expect(request.url?.path == "/api/collections/users/auth-refresh")
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "old-fictional-token")
        #expect(storage.token == "fictional-token")
        #expect(session.token == "fictional-token")
        #expect(!session.isRestoring)
    }

    @Test(arguments: [400, 401]) func expiredRefreshDeletesToken(status: Int) async {
        let storage = MemoryTokenStorage(token: "old-fictional-token")
        let session = EmpireSession(app: .empire, storage: storage, client: EmpireAuthClient(transport: FakeTransport(status: status)))
        await session.restore()
        #expect(storage.token == nil)
        #expect(session.token == nil)
        #expect(!session.isRestoring)
        #expect(!session.needsRestoreRetry)
    }

    @Test func refreshNetworkFailureKeepsSavedTokenForRetry() async {
        let storage = MemoryTokenStorage(token: "old-fictional-token")
        let transport = FakeTransport()
        transport.failure = URLError(.notConnectedToInternet)
        let session = EmpireSession(app: .empire, storage: storage, client: EmpireAuthClient(transport: transport))
        await session.restore()
        #expect(storage.token == "old-fictional-token")
        #expect(session.token == nil)
        #expect(session.error != nil)
        #expect(session.needsRestoreRetry)
        #expect(!session.isRestoring)
    }

    @Test func loginShowsPocketBaseMessage() async {
        let session = EmpireSession(app: .empire, storage: MemoryTokenStorage(), client: EmpireAuthClient(transport:
            FakeTransport(status: 403, data: Data(#"{"message":"Confirm your email first."}"#.utf8))))
        await session.login(email: "fictional@example.invalid", password: "fictional-password")
        #expect(session.error == "Confirm your email first.")
        #expect(session.token == nil)
    }

    @Test func keychainSavesReadsUpdatesAndDeletesOnSimulator() throws {
        let keychain = TokenKeychain(service: "de.ares-empire.empire.tests.\(UUID().uuidString)")
        defer { try? keychain.delete() }
        #expect(try keychain.read() == nil)
        try keychain.save("fictional-token-one")
        #expect(try keychain.read() == "fictional-token-one")
        try keychain.save("fictional-token-two")
        #expect(try keychain.read() == "fictional-token-two")
        try keychain.delete()
        #expect(try keychain.read() == nil)
        try keychain.delete()
    }

    @Test(arguments: [403, 503])
    func revokedOrUnavailableRestoreHandlesSavedSession(status: Int) async {
        let storage = MemoryTokenStorage()
        let transport = FakeTransport(data: authResponse())
        let session = EmpireSession(app: .empire, storage: storage, client: EmpireAuthClient(transport: transport))
        await session.login(email: "fictional@example.invalid", password: "fictional")
        transport.status = status
        transport.data = status == 503 ? Data() : Data(#"{"error":"Empire access revoked"}"#.utf8)
        await session.restore()
        if status == 503 {
            #expect(session.token != nil && storage.token != nil)
            #expect(session.error == "Login service unavailable, try again")
            #expect(session.needsRestoreRetry)
        } else {
            #expect(session.token == nil && storage.token == nil)
            #expect(!session.needsRestoreRetry)
            #expect(session.error == "Empire access revoked")
        }
    }

    @Test func coldRestore503RetainsStoredTokenAndOffersRetry() async {
        let storage = MemoryTokenStorage(token: "fictional")
        let session = EmpireSession(app: .empire, storage: storage, client: EmpireAuthClient(transport: FakeTransport(status: 503)))
        await session.restore()
        #expect(storage.token == "fictional")
        #expect(session.error == "Login service unavailable, try again")
        #expect(session.needsRestoreRetry)
    }

    @Test func firstLaunchDeletesOldTokenOnlyOnce() throws {
        let suite = "empire.tests.install.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("old-account", forKey: LoginMarker.key)
        let storage = MemoryTokenStorage(token: "fictional-old-install")
        try FirstLaunchTokenReset.run(storage: storage, defaults: defaults)
        #expect(storage.token == nil && defaults.bool(forKey: FirstLaunchTokenReset.key))
        #expect(LoginMarker.account(in: defaults) == nil)
        try storage.save("fictional-new-install")
        try FirstLaunchTokenReset.run(storage: storage, defaults: defaults)
        #expect(storage.token == "fictional-new-install")
    }

    @Test func transportHasNoDiskCache() {
        let configuration = URLSessionTransport().session.configuration
        #expect((configuration.urlCache?.diskCapacity ?? 0) == 0)
    }

    @Test func firstLaunchFlagIsNotSetWhenTokenDeletionFails() throws {
        let suite = "empire.tests.install.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("saved-account", forKey: LoginMarker.key)
        #expect(throws: (any Error).self) { try FirstLaunchTokenReset.run(storage: FailingTokenDeletion(), defaults: defaults) }
        #expect(LoginMarker.account(in: defaults) == "saved-account")
        #expect(!defaults.bool(forKey: FirstLaunchTokenReset.key))
    }

    @Test func accessRevocationReasonSurvivesCleanupFailure() async {
        let session = EmpireSession(app: .empire, storage: FailingTokenDeletion(), client: EmpireAuthClient(transport:
            FakeTransport(status: 403, data: Data(#"{"error":"No access to Empire"}"#.utf8))))
        await session.restore()
        #expect(session.error == "No access to Empire")
        #expect(session.token == nil && !session.needsRestoreRetry)
    }

    @Test(arguments: [401, 403, 503])
    func loginAuthFailuresRespectExistingSession(status: Int) async throws {
        let storage = MemoryTokenStorage()
        let auth = FakeTransport(data: authResponse())
        let session = EmpireSession(app: .empire, storage: storage, client: EmpireAuthClient(transport: auth))
        await session.login(email: "fictional@example.invalid", password: "fictional")
        auth.status = status
        auth.data = Data(#"{"error":"No access to Empire"}"#.utf8)
        await session.login(email: "fictional@example.invalid", password: "fictional")
        #expect(session.token != nil && storage.token != nil && session.isSignedIn)
        #expect(session.loginUnavailable == (status == 503))
        #expect(session.error != nil)
    }
}

@MainActor
private final class FakeTransport: HTTPTransport {
    var requests: [URLRequest] = []
    var status: Int
    var data: Data
    var failure: (any Error)?
    init(status: Int = 200, data: Data = Data()) { self.status = status; self.data = data }
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        if let failure { throw failure }
        return (data, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }

}

@MainActor
private final class MemoryTokenStorage: TokenStorage {
    var token: String?
    init(token: String? = nil) { self.token = token }
    func read() throws -> String? { token }
    func save(_ token: String) throws { self.token = token }
    func delete() throws { token = nil }
}

@MainActor
private func authResponse() -> Data {
    Data(#"{"token":"fictional-token","record":{"id":"fictional-user","approved":true,"services":["empire"]}}"#.utf8)
}

private struct FailingTokenDeletion: TokenStorage {
    func read() throws -> String? { "fictional" }
    func save(_ token: String) throws {}
    func delete() throws { throw CocoaError(.fileWriteNoPermission) }
}
