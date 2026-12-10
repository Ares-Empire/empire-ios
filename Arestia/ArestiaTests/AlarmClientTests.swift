import Foundation
import Testing
@testable import Arestia

struct AlarmClientTests {
    private let transport = FakeTransport()
    private let connection = Flat.connection()
    private var client: FlatdClient { FlatdClient(Flat.pairing(), transport: transport).gated(by: connection) }

    @Test func a409WithUnwatchedContactsReturnsTheListAndFlatdsMessage() async throws {
        transport.answer("POST /api/alarm/arm", status: 409, body: [
            "error": "Some alarm contacts are unwatched",
            "unwatched": [["device": "contact:door_1", "label": "Patio door", "why": "open"]]
        ])
        let answer = try await client.armAlarm(now: false, acceptUnwatched: false)
        #expect(answer == .unwatched([.init(id: "contact:door_1", label: "Patio door", reason: "open")],
                                     message: "Some alarm contacts are unwatched"))
    }

    @Test func a409WithoutUnwatchedContactsIsNotPossible() async {
        transport.answer("POST /api/alarm/arm", status: 409, body: ["error": "Cannot arm"])
        await #expect(throws: FlatdError.notPossible) {
            try await client.armAlarm(now: false, acceptUnwatched: false)
        }
        transport.answer("POST /api/alarm/arm", status: 409, body: ["error": "Cannot arm", "unwatched": []])
        await #expect(throws: FlatdError.notPossible) {
            try await client.armAlarm(now: false, acceptUnwatched: false)
        }
    }

    @Test func successfulArmReturnsFlatdsStateAndSendsBothChoices() async throws {
        transport.answer("POST /api/alarm/arm", body: ["state": "armed", "report": ["ok": true]])
        #expect(try await client.armAlarm(now: true, acceptUnwatched: false) == .done(FlatAlarm(state: .armed)))
        let request = try #require(transport.sent.first)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path() == "/api/alarm/arm")
        #expect(request.value(forHTTPHeaderField: "X-Flatd-Client") == "arestia")
        let body = try JSONDecoder().decode([String: Bool].self, from: #require(request.httpBody))
        #expect(body == ["now": true, "accept_unwatched": false])
    }

    @Test func disarmIsMarkedAsComingFromArestia() async throws {
        transport.answer("POST /api/alarm/disarm", body: ["state": "off"])
        #expect(try await client.disarmAlarm() == .done(FlatAlarm(state: .off, reportOK: nil)))
        let request = try #require(transport.sent.first)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path() == "/api/alarm/disarm")
        #expect(request.value(forHTTPHeaderField: "X-Flatd-Client") == "arestia")
        #expect(request.httpBody == Data("{}".utf8))
    }

    @Test func cancelWhileArmingIsLimitedToArmingAndReadsFlatdsRefusal() async throws {
        transport.answer("POST /api/alarm/disarm", status: 409, body: [
            "error": "The alarm is no longer arming", "alarm": ["state": "armed", "report": ["ok": true]]
        ])
        #expect(try await client.disarmAlarm(fromExiting: true) == .noLongerArming(FlatAlarm(state: .armed)))
        let request = try #require(transport.sent.first)
        let body = try JSONDecoder().decode([String: String].self, from: #require(request.httpBody))
        #expect(body == ["from": "exiting"])

        transport.answer("POST /api/alarm/disarm", body: ["state": "off"])
        #expect(try await client.disarmAlarm(fromExiting: true) == .done(FlatAlarm(state: .off, reportOK: nil)))
    }

    @Test func a409ToAPlainDisarmOrWithoutAnAlarmIsNotPossible() async {
        transport.answer("POST /api/alarm/disarm", status: 409, body: ["error": "Busy", "alarm": ["state": "armed"]])
        await #expect(throws: FlatdError.notPossible) { try await client.disarmAlarm() }
        transport.answer("POST /api/alarm/disarm", status: 409, body: ["error": "The alarm is no longer arming"])
        await #expect(throws: FlatdError.notPossible) { try await client.disarmAlarm(fromExiting: true) }
    }
}
