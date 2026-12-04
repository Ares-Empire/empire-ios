import Foundation

nonisolated struct MotionLight: Identifiable, Equatable, Sendable, Decodable {
    enum HeldBy: String, Sendable {
        case motion, manual, unknown
    }

    struct Now: Equatable, Sendable, Decodable {
        let plan: String?
        let phase: Int?
        let until: Date?

        private enum CodingKeys: String, CodingKey { case plan, phase, until }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            plan = try? container.decode(String.self, forKey: .plan)
            phase = try? container.decode(Int.self, forKey: .phase)
            until = (try? container.decode(String.self, forKey: .until)).flatMap(FlatdDate.parse)
        }
    }

    let id: String
    let label: String
    let sensor: String?
    let light: String?
    let timezone: String?
    let enabled: Bool
    let manualBrightness: Int?
    let schedule: Schedule
    let revision: Int?
    let updatedAt: Date?
    let now: Now?
    let heldBy: HeldBy?
    let error: String?

    private enum CodingKeys: String, CodingKey {
        case id, label, sensor, light, timezone, enabled, schedule, revision, now, error
        case manualBrightness = "manual_brightness"
        case updatedAt = "updated_at"
        case heldBy = "held_by"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        label = (try? container.decode(String.self, forKey: .label)) ?? id
        sensor = try? container.decode(String.self, forKey: .sensor)
        light = try? container.decode(String.self, forKey: .light)
        timezone = try? container.decode(String.self, forKey: .timezone)
        enabled = (try? container.decode(Bool.self, forKey: .enabled)) ?? false
        manualBrightness = try? container.decode(Int.self, forKey: .manualBrightness)
        error = try? container.decode(String.self, forKey: .error)
        // If flatd could not use its stored settings and has no schedule to show, offer an empty editor for repair.
        schedule = (try? container.decodeIfPresent(Schedule.self, forKey: .schedule))
            ?? (error == nil ? Schedule(readOnly: .null) : Schedule(mode: .everyDay))
        revision = try? container.decode(Int.self, forKey: .revision)
        updatedAt = (try? container.decode(String.self, forKey: .updatedAt)).flatMap(FlatdDate.parse)
        now = try? container.decode(Now.self, forKey: .now)
        heldBy = (try? container.decode(String.self, forKey: .heldBy)).map { HeldBy(rawValue: $0) ?? .unknown }
    }

    var activePhase: Phase? {
        guard let plan = now?.plan, let index = now?.phase else { return nil }
        return schedule.phase(plan: plan, index: index)
    }

    struct Phase: Codable, Equatable, Sendable {
        var name: String
        var from: String
        var to: String
        var motion: Bool
        var brightness: Int
        var stayOn: Int
        var onlyWhenDark: Bool

        private enum CodingKeys: String, CodingKey {
            case name, from, to, motion, brightness
            case stayOn = "stay_on_s"
            case onlyWhenDark = "only_when_dark"
        }
    }

    struct Schedule: Codable, Equatable, Sendable {
        enum Mode: String, CaseIterable, Sendable {
            case everyDay = "every_day"
            case weekdaysWeekend = "weekdays_weekend"
            case eachDay = "each_day"

            var planKeys: [String] {
                switch self {
                case .everyDay: ["every_day"]
                case .weekdaysWeekend: ["weekdays", "weekend"]
                case .eachDay: Schedule.days
                }
            }

            func plan(for day: String) -> String {
                switch self {
                case .everyDay: "every_day"
                case .weekdaysWeekend: day == "sat" || day == "sun" ? "weekend" : "weekdays"
                case .eachDay: day
                }
            }
        }

        static let days = ["mon", "tue", "wed", "thu", "fri", "sat", "sun"]

        let mode: Mode?
        var plans: [String: [Phase]]
        /// Keep the original JSON for settings this version cannot edit.
        let original: JSONValue?

        var isEditable: Bool { mode != nil && original == nil }

        var modeID: String? {
            if let mode { return mode.rawValue }
            if case let .object(fields)? = original, case let .string(value)? = fields["mode"] { return value }
            return nil
        }

        init(mode: Mode, plans: [String: [Phase]] = [:]) {
            self.mode = mode
            self.plans = plans
            original = nil
        }

        init(readOnly original: JSONValue) {
            mode = nil
            plans = [:]
            self.original = original
        }

        init(from decoder: Decoder) throws {
            let raw = try JSONValue(from: decoder)
            let fields: [String: JSONValue]
            if case let .object(value) = raw { fields = value } else { fields = [:] }
            if case let .string(value)? = fields["mode"] { mode = Mode(rawValue: value) } else { mode = nil }

            let container = try? decoder.container(keyedBy: CodingKeys.self)
            if let mode, let decoded = try? container?.decode([String: [Phase]].self, forKey: .plans),
               Set(decoded.keys).isSubset(of: mode.planKeys) {
                plans = decoded
                original = nil
            } else {
                // A plan with a new shape cannot stop other readable plans from being shown.
                let known = try? container?.decode([String: ReadablePlan].self, forKey: .plans)
                plans = known?.compactMapValues(\.phases) ?? [:]
                original = raw
            }
        }

        private enum CodingKeys: String, CodingKey { case mode, plans }

        private struct ReadablePlan: Decodable {
            let phases: [Phase]?

            init(from decoder: Decoder) throws {
                phases = try? [Phase](from: decoder)
            }
        }

        func encode(to encoder: Encoder) throws {
            if let original {
                try original.encode(to: encoder)
                return
            }
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encodeIfPresent(mode?.rawValue, forKey: .mode)
            try container.encode(plans, forKey: .plans)
        }

        func phase(plan: String, index: Int) -> Phase? {
            guard let phases = plans[plan], phases.indices.contains(index) else { return nil }
            return phases[index]
        }
    }

    struct Problem: Equatable, Sendable, Decodable {
        struct Location: Equatable, Sendable, Decodable {
            let plan: String
            let phase: Int
        }

        let kind: String
        var plan: String? = nil
        var phase: Int? = nil
        var other: Location? = nil

        private enum CodingKeys: String, CodingKey { case kind, plan, phase, other }

        init(kind: String, plan: String? = nil, phase: Int? = nil, other: Location? = nil) {
            self.kind = kind
            self.plan = plan
            self.phase = phase
            self.other = other
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            kind = (try? container.decode(String.self, forKey: .kind)) ?? ""
            plan = try? container.decode(String.self, forKey: .plan)
            phase = try? container.decode(Int.self, forKey: .phase)
            other = try? container.decode(Location.self, forKey: .other)
        }
    }

    struct Patch: Encodable, Sendable {
        var enabled: Bool? = nil
        var manualBrightness: Int? = nil
        var schedule: Schedule? = nil
        var revision: Int? = nil

        private enum CodingKeys: String, CodingKey {
            case enabled, schedule, revision
            case manualBrightness = "manual_brightness"
        }
    }

    enum Update: Equatable, Sendable {
        case saved(MotionLight)
        case problems([Problem])
        case changedElsewhere(MotionLight)
    }
}
