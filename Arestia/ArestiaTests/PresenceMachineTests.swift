import Foundation
import Testing
@testable import Arestia

struct PresenceMachineTests {
    typealias Machine = PresenceMachine
    let response = Data(repeating: 1, count: 73)
    let now = Date(timeIntervalSince1970: 100)
    let start: [Machine.Command] = [.connecting, .retrieve]

    func connected(age: TimeInterval = 100) -> Machine {
        var link = Machine(enrolledAt: now.addingTimeInterval(-age))
        #expect(link.receive(.poweredOn) == start)
        #expect(link.receive(.retrieved(.disconnected)) == [.connect])
        #expect(link.receive(.connected) == [.discover])
        return link
    }

    func waiting(age: TimeInterval = 100) -> Machine {
        var link = connected(age: age)
        #expect(link.receive(.discovered(.init(), mtu: 97)) == [.subscribeResult])
        #expect(link.receive(.resultSubscribed) == [.subscribeChallenge])
        return link
    }

    func answer(_ link: inout Machine, nonce: UInt8 = 1) {
        let event = Machine.Event.challenge(Data([1]) + Data(repeating: nonce, count: 96))
        let commands = link.receive(event, respond: { _ in response })
        #expect(commands == [.write(response)])
    }

    @Test func willRestoreStateBeforePowerOn() {
        var link = Machine(enrolledAt: now)
        #expect(link.receive(.willRestoreState).isEmpty)
        #expect(link.receive(.result(Data([1, 0]))).isEmpty)
        let challenge = Data(repeating: 1, count: 97)
        #expect(link.receive(.challenge(challenge)).isEmpty)
        #expect(link.receive(.poweredOn) == start)
        #expect(link.receive(.retrieved(.connected)) == [.discover])
        let commands = link.receive(.discovered(.init(result: true, challenge: true), mtu: 97), respond: { frame in
            #expect(frame == challenge)
            return response
        })
        #expect(commands == [.ignoredResult, .write(response)])
        #expect(link.receive(.result(Data([1, 0])), now: now) == [.record(now)])
    }

    @Test func invalidChallengeWhileOutstanding() {
        var link = waiting()
        answer(&link)
        let valid = Data(repeating: 1, count: 97)
        let ignored = link.receive(.challenge(valid), verify: { _ in }, respond: { _ in
            Issue.record("Signed twice")
            return response
        })
        #expect(ignored == [.ignoredChallenge])
        #expect(link.failures == 0)
        var badSignature = link
        let rejected = badSignature.receive(.challenge(valid), verify: { _ in throw FlatdError.invalidAnswer },
                                             respond: { _ in
            Issue.record("Signed a challenge with a bad signature")
            return response
        })
        #expect(rejected == [.cancel])
        #expect(badSignature.failures == 1)
        #expect(link.receive(.challenge(Data())) == [.cancel])
        #expect(link.receive(.challenge(Data())).isEmpty)
        #expect(link.receive(.disconnected) == start)
        #expect(link.failures == 1)
    }

    @Test func unverifiedStreakSurvivesRelaunch() {
        let key = "Presence.\(UUID())"
        let history = PresenceHistory(key: key)
        defer {
            UserDefaults.standard.removeObject(forKey: key + ".failures")
            UserDefaults.standard.removeObject(forKey: key + ".stop")
        }
        var link = history.restore(enrolledAt: now)
        _ = link.receive(.poweredOn)
        for _ in 0..<2 {
            _ = link.receive(.retrieved(.disconnected))
            #expect(link.receive(.failedToConnect) == start)
        }
        #expect(link.failures == 2)
        history.save(link.progress)
        var restored = history.restore(enrolledAt: now)
        #expect(restored.failures == 2)
        _ = restored.receive(.poweredOn)
        _ = restored.receive(.retrieved(.connecting))
        #expect(restored.receive(.failedToConnect) == [.stop(.failures)])
        history.save(restored.progress)
        #expect(history.restore(enrolledAt: now).stopped == .failures)
        _ = restored.receive(.foreground)
        _ = restored.receive(.failedToConnect)
        _ = restored.receive(.retrieved(.connected))
        _ = restored.receive(.discovered(.init(result: true, challenge: true), mtu: 97))
        answer(&restored)
        _ = restored.receive(.result(Data([1, 0])))
        history.save(restored.progress)
        let verified = history.restore(enrolledAt: now)
        #expect(verified.failures == 0 && verified.stopped == nil)
    }

    @Test func restoresExistingWork() {
        var link = Machine(enrolledAt: now)
        #expect(link.receive(.poweredOn) == start)
        #expect(link.receive(.retrieved(.connecting)).isEmpty)
        #expect(link.receive(.poweredOn).isEmpty)
        #expect(link.receive(.connected) == [.discover])
        #expect(link.receive(.discovered(.init(result: true), mtu: 97)) == [.subscribeChallenge])
        #expect(link.receive(.disconnected) == start)
        #expect(link.receive(.retrieved(.connected)) == [.discover])
        #expect(link.receive(.discovered(.init(result: true, challenge: true), mtu: 97)).isEmpty)
        answer(&link)
        #expect(link.receive(.result(Data([1, 0])), now: now) == [.record(now)])
        #expect(link.receive(.disconnected) == start)
        #expect(link.failures == 0)
    }

    @Test func mtuMayGrowAndResultMustBeNotifyingFirst() {
        var link = connected()
        #expect(link.receive(.discovered(.init(), mtu: 20)) == [.waitForMTU])
        #expect(link.receive(.mtu(96, expired: false)).isEmpty)
        #expect(link.receive(.mtu(97, expired: false)) == [.subscribeResult])
        var early = link
        #expect(early.receive(.challenge(response)) == [.cancel])
        #expect(early.failures == 1)
        #expect(link.receive(.resultSubscribed) == [.subscribeChallenge])
        // The challenge can arrive before iOS confirms its subscription.
        answer(&link)
        #expect(link.receive(.challengeSubscribed).isEmpty)
        #expect(link.receive(.mtu(20, expired: true)).isEmpty)
        var small = connected()
        #expect(small.receive(.discovered(.init(), mtu: 96)) == [.waitForMTU])
        #expect(small.receive(.mtu(96, expired: true)) == [.cancel])
        #expect(small.receive(.disconnected) == start)
        #expect(small.failures == 1)
    }

    @Test func retryAndIgnoredResults() {
        var link = waiting()
        #expect(link.receive(.result(Data([1, 0]))) == [.ignoredResult])
        answer(&link)
        #expect(link.receive(.result(Data([1, 3]))).isEmpty)
        #expect(link.receive(.result(Data([1, 2]))) == [.ignoredResult])
        answer(&link, nonce: 2)
        #expect(link.receive(.result(Data([1, 0])), now: now) == [.record(now)])
        #expect(link.receive(.result(Data([1, 1]))) == [.ignoredResult])
        #expect(link.receive(.disconnected) == start)
        #expect(link.failures == 0)
    }

    @Test func noSecondSignatureOnTheSameChallenge() {
        var link = waiting()
        answer(&link)
        _ = link.receive(.result(Data([1, 3])))
        let commands = link.receive(.challenge(Data(repeating: 1, count: 97)), respond: { _ in
            Issue.record("Repeated the signature")
            return response
        })
        #expect(commands == [.cancel])
    }

    @Test(arguments: [Data(), Data([1]), Data([2, 0]), Data([1, 4]), Data([1, 0, 0])])
    func malformedResultCountsOnce(_ data: Data) {
        var link = waiting()
        answer(&link)
        #expect(link.receive(.result(data)) == [.cancel])
        #expect(link.receive(.failed).isEmpty)
        #expect(link.receive(.disconnected) == start)
        #expect(link.failures == 1)
    }

    @Test func threeAttemptsAndStaleCallbacks() {
        var link = waiting()
        let old = link.generation
        #expect(link.receive(.challenge(Data(repeating: 0, count: 97))) == [.cancel])
        #expect(link.failures == 1)
        #expect(link.receive(.disconnected) == start)
        #expect(link.receive(.disconnected, generation: old).isEmpty)
        #expect(link.receive(.retrieved(.disconnected)) == [.connect])
        #expect(link.receive(.failedToConnect) == start)
        #expect(link.receive(.retrieved(.connected)) == [.discover])
        #expect(link.receive(.disconnected) == [.stop(.failures)])
        #expect(link.receive(.poweredOn).isEmpty)
        #expect(link.receive(.foreground) == start)
        #expect(link.failures == 0)
    }

    @Test func stopsCancelAndWaitForDisconnect() {
        var link = waiting(age: 60)
        answer(&link)
        #expect(link.receive(.result(Data([1, 1])), now: now) == [.cancel, .stop(.unknownKey)])
        #expect(link.receive(.confirmedAtHome).isEmpty)
        #expect(link.receive(.disconnected) == start)
        var recent = waiting(age: 59)
        answer(&recent)
        #expect(recent.receive(.result(Data([1, 1])), now: now) == [.cancel])
        #expect(recent.receive(.disconnected) == start)
        #expect(recent.failures == 1)
        var bad = waiting(age: 1)
        answer(&bad)
        #expect(bad.receive(.result(Data([1, 2])), now: now) == [.cancel, .stop(.badSignature)])
        #expect(bad.receive(.disconnected).isEmpty)
        #expect(bad.receive(.confirmedAtHome).isEmpty)
        #expect(bad.receive(.setup) == start)
    }

    @Test func powerAndRemoval() {
        var link = waiting()
        answer(&link)
        _ = link.receive(.result(Data([1, 2])))
        #expect(link.receive(.poweredOff) == [.cancel, .off])
        #expect(link.receive(.poweredOn) == start)
        #expect(link.receive(.unauthorized) == [.cancel, .stop(.unauthorized)])
        #expect(link.receive(.foreground).isEmpty)
        #expect(link.receive(.poweredOn) == start)
        #expect(link.receive(.retrieved(.connecting)).isEmpty)
        #expect(link.receive(.removed) == [.cancel])
        #expect(link.receive(.connected).isEmpty)
        #expect(link.receive(.disconnected).isEmpty)
        #expect(link.receive(.foreground).isEmpty)
        #expect(link.receive(.poweredOn).isEmpty)
    }
}
