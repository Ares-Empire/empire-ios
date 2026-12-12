import CryptoKit
import Foundation

nonisolated enum PresenceStop: String, Codable, Sendable {
    case unknownKey, badSignature, failures, unauthorized, locked
}

/// The radio owns one machine. All peripheral callbacks, including the MTU deadline, carry the
/// generation they were issued for. A cancellation drains through disconnect before the next attempt.
nonisolated struct PresenceMachine {
    enum Event {
        case willRestoreState, poweredOn, poweredOff, unauthorized, foreground, setup, confirmedAtHome, removed
        case retrieved(Connection), connected, failedToConnect, disconnected
        case discovered(Subscriptions, mtu: Int), mtu(Int, expired: Bool)
        case resultSubscribed, challengeSubscribed, challenge(Data), result(Data), failed
    }

    enum Connection { case disconnected, connecting, connected, disconnecting }

    struct Subscriptions {
        var result = false
        var challenge = false
    }

    enum Command: Equatable {
        case retrieve, connect, discover, waitForMTU, subscribeResult, subscribeChallenge
        case write(Data), cancel, record(Date), stop(PresenceStop), connecting, off, ignoredResult, ignoredChallenge
    }

    private enum Phase: Equatable {
        case idle, retrieving, connecting, discovering, mtu, result, listening, outstanding, verified, ending, removed
    }

    private var phase = Phase.idle
    private var subscriptions = Subscriptions()
    // Only the restored connection may supply notifications before power-on. Keep them
    // through discovery and the MTU gate, then release them before issuing any writes.
    private var restored: [Event]?
    private var powered = false
    private var wasOff = false
    private var answered = Set<SHA256.Digest>()
    private(set) var generation = 0
    private(set) var failures = 0
    private(set) var stopped: PresenceStop?
    private let enrolledAt: Date?

    init(enrolledAt: Date?, stopped: PresenceStop? = nil, failures: Int = 0) {
        self.enrolledAt = enrolledAt
        self.stopped = stopped
        self.failures = failures
    }

    struct Progress: Equatable, Sendable {
        let failures: Int
        let stopped: PresenceStop?
    }

    var progress: Progress { Progress(failures: failures, stopped: stopped) }
    var waitingForMTU: Bool { phase == .mtu }

    mutating func receive(_ event: Event, generation source: Int? = nil, now: Date = .now,
                          verify: (Data) throws -> Void = { _ in throw FlatdError.invalidAnswer },
                          respond: (Data) throws -> Data = { _ in throw FlatdError.invalidAnswer }) -> [Command] {
        guard phase != .removed, source == nil || generation == source else { return [] }
        if restored != nil {
            switch event {
            case .challenge, .result:
                // The board can send one challenge and one retry. Bound the queue even
                // for a misbehaving board and fail the attempt on overflow.
                if let count = restored?.count, count < 4 { restored?.append(event) }
                else { restored = [.failed] }
                return []
            case .retrieved(.connected): break
            case .retrieved, .disconnected, .failedToConnect, .failed, .removed, .poweredOff, .unauthorized:
                restored = nil
            default: break
            }
        }
        var commands = transition(event, now: now, verify: verify, respond: respond)
        if phase == .ending { restored = nil }
        if phase == .listening, let pending = restored {
            restored = nil
            for value in pending {
                // A result received before our first write has no outstanding response.
                if case .result = value { commands.append(.ignoredResult); continue }
                commands += transition(value, now: now, verify: verify, respond: respond)
                if phase == .ending { break }
            }
        }
        return commands
    }

    private mutating func transition(_ event: Event, now: Date, verify: (Data) throws -> Void,
                                     respond: (Data) throws -> Data) -> [Command] {
        switch event {
        case .willRestoreState:
            if phase == .idle, stopped == nil { restored = [] }
            return []
        case .removed:
            phase = .removed
            generation += 1
            return [.cancel]
        case .unauthorized, .poweredOff:
            powered = false
            phase = .idle
            generation += 1
            if case .unauthorized = event {
                stopped = .unauthorized
                return [.cancel, .stop(.unauthorized)]
            }
            wasOff = true
            return [.cancel, .off]
        case .poweredOn:
            powered = true
            if wasOff || stopped == .unauthorized {
                wasOff = false
                resume()
            }
            return begin()
        case .confirmedAtHome:
            guard stopped == .unknownKey else { return [] }
            resume()
            return begin()
        case .foreground, .setup:
            guard stopped != nil else { return [] }
            resume()
            return begin()
        case let .retrieved(connection):
            guard phase == .retrieving else { return [] }
            switch connection {
            case .disconnected: phase = .connecting; return [.connect]
            case .connecting: phase = .connecting; return []
            case .connected: phase = .discovering; return [.discover]
            case .disconnecting: phase = .ending; return []
            }
        case .connected:
            guard phase == .connecting else { return [] }
            phase = .discovering
            return [.discover]
        case .failedToConnect, .disconnected:
            guard phase != .idle else { return [] }
            if phase == .ending || phase == .verified {
                phase = .idle
                return begin()
            }
            return fail(disconnected: true)
        case let .discovered(current, mtu):
            guard phase == .discovering else { return [] }
            subscriptions = current
            phase = .mtu
            return mtu >= 97 ? subscribe() : [.waitForMTU]
        case let .mtu(size, expired):
            guard phase == .mtu else { return [] }
            if size >= 97 { return subscribe() }
            return expired ? fail() : []
        case .resultSubscribed:
            guard phase == .result else { return [] }
            subscriptions.result = true
            return subscribe()
        case .challengeSubscribed:
            return []
        case let .challenge(frame):
            // A notification may beat the challenge CCC callback. Never save a nonce.
            guard phase != .ending, phase != .idle else { return [] }
            guard frame.count == 97, frame.first == 1 else { return fail(invalidChallenge: true) }
            guard phase == .listening else {
                do { try verify(frame) }
                catch { return fail(invalidChallenge: true) }
                return [.ignoredChallenge]
            }
            guard answered.count < 2,
                  answered.insert(SHA256.hash(data: frame.dropFirst().prefix(32))).inserted,
                  let response = try? respond(frame), response.count == 73 else { return fail() }
            phase = .outstanding
            return [.write(response)]
        case let .result(frame):
            guard phase == .outstanding else { return [.ignoredResult] }
            guard frame.count == 2, frame.first == 1 else { return fail() }
            switch frame.last {
            case 0:
                failures = 0
                phase = .verified
                return [.record(now)]
            case 1:
                let recent = enrolledAt.map { (0..<60).contains(now.timeIntervalSince($0)) } ?? false
                return fail(reason: recent ? nil : .unknownKey)
            case 2: return fail(reason: .badSignature)
            case 3: phase = .listening; return []
            default: return fail()
            }
        case .failed:
            guard phase != .ending, phase != .idle else { return [] }
            return fail()
        }
    }

    private mutating func subscribe() -> [Command] {
        guard subscriptions.result else {
            phase = .result
            return [.subscribeResult]
        }
        phase = .listening
        return subscriptions.challenge ? [] : [.subscribeChallenge]
    }

    private mutating func resume() {
        failures = 0
        stopped = nil
    }

    private mutating func begin() -> [Command] {
        guard powered, stopped == nil, phase == .idle else { return [] }
        generation += 1
        phase = .retrieving
        answered.removeAll()
        return [.connecting, .retrieve]
    }

    private mutating func fail(disconnected: Bool = false, reason: PresenceStop? = nil,
                               invalidChallenge: Bool = false) -> [Command] {
        if phase != .verified || invalidChallenge { failures += 1 }
        phase = disconnected ? .idle : .ending
        var commands: [Command] = disconnected ? [] : [.cancel]
        if let stop = reason ?? (failures >= 3 ? .failures : nil) {
            stopped = stop
            commands.append(.stop(stop))
        } else if disconnected {
            commands += begin()
        }
        return commands
    }
}
