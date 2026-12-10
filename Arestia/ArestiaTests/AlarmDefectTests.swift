import Foundation
import XCTest
@testable import Arestia

nonisolated final class AlarmDefectTests: XCTestCase {
    func testNestedAlarmEventWithoutStateIsIgnored() {
        let event = FlatEvent.decode(Data(#"{"type":"alarm","alarm":{"cause":"contact:door_1"}}"#.utf8))
        XCTExpectFailure("B423d defect: A nested alarm event without state replaces the card with Alarm: unknown.") {
            XCTAssertEqual(event, .other)
        }
    }

    @MainActor
    func testLateUnwatchedRefusalDoesNotShowAnArmConfirmation() async throws {
        let flat = try AlarmStoreFixture()
        let reply = AsyncStep()
        defer {
            reply.release()
            flat.store.retire()
        }
        try await flat.start(with: .off)
        flat.refuseArmForOpenDoor { await reply.wait() }
        flat.store.armAlarm()
        guard await eventually({ reply.entered }) else { return XCTFail("The arm request did not reach flatd.") }

        flat.events.send(.alarm(FlatAlarm(state: .armed)))
        guard await eventually({ flat.store.alarm?.state == .armed }) else {
            return XCTFail("The newer armed event did not reach the store.")
        }
        reply.release()
        guard await eventually({ !flat.store.isWorkingOnAlarm }) else { return XCTFail("The arm request did not finish.") }
        XCTAssertEqual(flat.store.alarm?.state, .armed)
        XCTExpectFailure("B423d defect: An old arm refusal opens Arm anyway? after flatd has already armed.") {
            XCTAssertNil(flat.store.armConfirmation)
        }
    }

    @MainActor
    func testCancellingArmingLimitsTheDisarmToExiting() async throws {
        let flat = try AlarmStoreFixture()
        defer { flat.store.retire() }
        try await flat.start(with: .exiting)
        flat.store.confirmOwner = { _ in .cancelled }
        flat.transport.answer("POST /api/alarm/disarm", body: ["state": "off"])

        flat.store.disarmAlarm()
        guard await eventually({ !flat.store.isWorkingOnAlarm }) else {
            return XCTFail("Cancel did not finish.")
        }
        XCTAssertEqual(flat.posts.map { $0.url?.path() }, ["/api/alarm/disarm"])
        let request = try XCTUnwrap(flat.posts.first)
        let body = try JSONDecoder().decode([String: String].self, from: XCTUnwrap(request.httpBody))
        XCTExpectFailure("B423d defect: Cancel sends an unrestricted disarm, which can turn off an already armed alarm without authentication.") {
            XCTAssertEqual(body, ["from": "exiting"])
        }
    }
}
