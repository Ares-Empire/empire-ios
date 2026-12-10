import Foundation

// flatd's alarm (contract v1.11, as after B423a round 2): `GET /api/alarm`, `POST /api/alarm/arm`,
// `POST /api/alarm/disarm`, the snapshot's `alarm` field and an `alarm` event per change. flatd decides everything
// (states, timers, what is watched); the app shows what flatd says and sends the person's choice. Read leniently: an
// unknown state is `.unknown`, a missing field is nil or empty, a device named by id only shows under the name the app
// knows for it.

/// The alarm as flatd has it now.
nonisolated struct FlatAlarm: Equatable, Sendable, Decodable {
    enum State: Equatable, Sendable {
        case off
        /// Armed and waiting for the front door to close (it arms 15 s later), or to expire back to off.
        case exiting
        case armed
        /// The front door opened while armed: turn it off before `deadline`, or it becomes `alarm`.
        case entry
        case alarm
        /// A word this app does not know (a newer flatd).
        case unknown(String)

        init(raw: String) {
            switch raw {
            case "off": self = .off
            case "exiting": self = .exiting
            case "armed": self = .armed
            case "entry": self = .entry
            case "alarm": self = .alarm
            default: self = .unknown(raw)
            }
        }

        /// Watching the flat: anything but off (and unknown, which the app never treats as either).
        var isOn: Bool {
            switch self {
            case .exiting, .armed, .entry, .alarm: true
            case .off, .unknown: false
            }
        }

        /// The front door's grace runs or the alarm went off.
        var isUrgent: Bool { self == .entry || self == .alarm }

        /// Turning it off asks for the owner first (Turn off, It was me). Off needs nothing, and Cancel while arming is
        /// limited to arming by flatd itself (`{"from": "exiting"}`).
        var needsOwnerToTurnOff: Bool {
            switch self {
            case .armed, .entry, .alarm, .unknown: true
            case .off, .exiting: false
            }
        }
    }

    /// A device flatd names in the alarm (`cause`, `unwatched`, `trouble`): its id, flatd's name for it when it sent
    /// one, why (`open`, `offline`, …), when, and flatd's note on it (a cause's `"late report"`).
    struct Item: Equatable, Sendable, Decodable {
        let id: String?
        let label: String?
        let reason: String?
        let at: Date?
        let note: String?

        init(id: String?, label: String? = nil, reason: String? = nil, at: Date? = nil, note: String? = nil) {
            self.id = id
            self.label = label
            self.reason = reason
            self.at = at
            self.note = note
        }

        /// The door's opening reached flatd late (its radio frame came out of order, after arming), and flatd took it
        /// as a real opening (flatd alarm API after B423a round 2: `cause.note` is `"late report"`, `cause.at` the time
        /// the door opened). Read leniently: any note with the word "late" in any case ("Late", "late_report"), but not
        /// a word that merely contains it ("stale"); any other note is an ordinary opening.
        var isLateReport: Bool {
            guard let note else { return false }
            return note.lowercased().split(whereSeparator: { !$0.isLetter }).contains("late")
        }

        /// Whether every door in `unwatched` is in `agreed` for the same reason (by id, or by name without one): then
        /// "Arm anyway" for `agreed` still means what the person was asked; a door or reason not in it is asked again.
        static func all(_ unwatched: [Item], within agreed: [Item]) -> Bool {
            let agreed = Set(agreed.map(Door.init))
            return unwatched.allSatisfy { agreed.contains(Door($0)) }
        }

        private struct Door: Hashable {
            let door: String?
            let reason: String?

            init(_ item: Item) {
                door = item.id ?? item.label
                reason = item.reason
            }
        }

        private enum Keys: String, CodingKey { case id, device, label, name, reason, why, state, at, time, since, note }

        /// A plain string is a device id; an object may name it `id` or `device`, its name `label` or `name`, why
        /// `reason`, `why` or `state`, when `at`, `time` or `since`, and add a `note`.
        init(from decoder: Decoder) throws {
            if let single = try? decoder.singleValueContainer(), let id = try? single.decode(String.self) {
                self.init(id: id)
                return
            }
            let values = try decoder.container(keyedBy: Keys.self)
            func text(_ keys: Keys...) -> String? {
                for key in keys {
                    if let value = try? values.decodeIfPresent(String.self, forKey: key),
                       !value.trimmingCharacters(in: .whitespaces).isEmpty { return value }
                }
                return nil
            }
            self.init(id: text(.id, .device), label: text(.label, .name), reason: text(.reason, .why, .state),
                      at: text(.at, .time, .since).flatMap(FlatdDate.parse), note: text(.note))
        }
    }

    struct Report: Equatable, Sendable {
        /// Off-site alerts work (flatd's report to Aresus is acknowledged); nil when flatd did not say.
        let ok: Bool?
    }

    let state: State
    let since: Date?
    /// When the entry grace ends (state `entry`).
    let deadline: Date?
    /// What started `entry` or `alarm`.
    let cause: Item?
    /// What is not watched while armed (open or offline when it was armed).
    let unwatched: [Item]
    /// Watched doors that went offline while armed.
    let trouble: [Item]
    let report: Report

    init(state: State, since: Date? = nil, deadline: Date? = nil, cause: Item? = nil, unwatched: [Item] = [],
         trouble: [Item] = [], reportOK: Bool? = true) {
        self.state = state
        self.since = since
        self.deadline = deadline
        self.cause = cause
        self.unwatched = unwatched
        self.trouble = trouble
        report = Report(ok: reportOK)
    }

    private enum Keys: String, CodingKey { case state, since, deadline, cause, unwatched, trouble, report }
    private enum ReportKeys: String, CodingKey { case ok }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Keys.self)
        // Without a state word this is not an alarm object (the caller decides what that means).
        let raw = try values.decode(String.self, forKey: .state)
        state = State(raw: raw)
        since = ((try? values.decodeIfPresent(String.self, forKey: .since)) ?? nil).flatMap(FlatdDate.parse)
        deadline = ((try? values.decodeIfPresent(String.self, forKey: .deadline)) ?? nil).flatMap(FlatdDate.parse)
        cause = (try? values.decodeIfPresent(Item.self, forKey: .cause)) ?? nil
        unwatched = Self.items(values, .unwatched)
        trouble = Self.items(values, .trouble)
        let ok = (try? values.nestedContainer(keyedBy: ReportKeys.self, forKey: .report))
            .flatMap { (try? $0.decodeIfPresent(Bool.self, forKey: .ok)) ?? nil }
        report = Report(ok: ok)
    }

    /// A list of items, each read on its own (one the app cannot read is dropped, never the whole list).
    private static func items(_ values: KeyedDecodingContainer<Keys>, _ key: Keys) -> [Item] {
        guard let list = try? values.decodeIfPresent([Lenient].self, forKey: key) else { return [] }
        return list.compactMap(\.item)
    }

    fileprivate struct Lenient: Decodable {
        let item: Item?
        init(from decoder: Decoder) throws { item = try? Item(from: decoder) }
    }
}

/// flatd's 409 to arming: `{"error": "…", "unwatched": […]}`.
nonisolated struct AlarmUnwatchedRefusal: Decodable, Sendable {
    let unwatched: [FlatAlarm.Item]
    let sentence: String?

    private enum Keys: String, CodingKey { case unwatched, error, message }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Keys.self)
        unwatched = ((try? values.decode([FlatAlarm.Lenient].self, forKey: .unwatched)) ?? []).compactMap(\.item)
        sentence = [Keys.error, .message].lazy
            .compactMap { (try? values.decodeIfPresent(String.self, forKey: $0))??.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
    }
}

/// flatd's 409 to a Cancel while arming (`{"from": "exiting"}`): `{"error": "…", "alarm": <the alarm now>}`.
nonisolated struct AlarmNoLongerArming: Decodable, Sendable {
    let alarm: FlatAlarm
}

/// What flatd answered to "Turn off", "It was me" or "Cancel".
nonisolated enum AlarmDisarmAnswer: Equatable, Sendable {
    /// flatd took it: the alarm as it is now (off).
    case done(FlatAlarm)
    /// Cancel came too late: arming had already ended (armed, or expired back to off). The alarm as flatd has it now;
    /// nothing was switched off.
    case noLongerArming(FlatAlarm)
}

/// What flatd answered to "Turn on".
nonisolated enum AlarmArmAnswer: Equatable, Sendable {
    /// flatd took it: the alarm as it is now (usually `exiting`, or `armed` for Arm now).
    case done(FlatAlarm)
    /// 409: something is open or offline. Arm anyway (`accept_unwatched: true`) only after the person said so.
    case unwatched([FlatAlarm.Item], message: String?)
}

/// The alarm in the event stream's snapshot: flatd says nothing (an older flatd, or no `[alarm]` in its config: no
/// alarm on Home at all) or the alarm as it is.
nonisolated enum AlarmSnapshot: Equatable, Sendable {
    case absent
    case present(FlatAlarm)

    var alarm: FlatAlarm? { if case let .present(alarm) = self { alarm } else { nil } }
}
