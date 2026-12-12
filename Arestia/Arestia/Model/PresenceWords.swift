import Foundation

nonisolated enum PresenceRow: Equatable {
    case notSetUp, homeRequired, pair, on, missing

    init(enrolled: Bool, accessory: Bool, missing: Bool, route: HomeRoute?) {
        if !enrolled { self = route == .remote ? .homeRequired : .notSetUp }
        else if missing { self = .missing }
        else { self = accessory ? .on : .pair }
    }

    func text(language: AppLanguage = .current) -> String {
        switch self {
        case .notSetUp: language.string("Not set up")
        case .homeRequired: language.string("Set up at home")
        case .pair: language.string("Pair the board")
        case .on: language.string("On")
        case .missing: language.string("Set up again at home")
        }
    }
}

nonisolated enum PresenceLine: Equatable {
    case here(Date), away(Date), unknown(String?), missing
    case verified(Date), connecting, off, stopped(PresenceStop)

    var tone: StatusTone {
        switch self {
        // Only what needs the owner's action is an issue; unknown and Bluetooth off are states, not faults.
        case .here: .active
        case .missing, .stopped: .issue
        case .away, .unknown, .verified, .connecting, .off: .inactive
        }
    }

    func text(language: AppLanguage = .current) -> String {
        func time(_ date: Date) -> String {
            date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: language.locale))
        }
        switch self {
        case let .here(date): return language.string("This iPhone: here since \(time(date))")
        case let .away(date): return language.string("This iPhone: not here since \(time(date))")
        case let .unknown(reason):
            let word = Self.board(reason, language)
            return language.string("This iPhone: unknown (board: \(word))")
        case .missing: return language.string("Set up again at home")
        case let .verified(date): return language.string("Bluetooth: verified \(time(date))")
        case .connecting: return language.string("Bluetooth: connecting")
        case .off: return language.string("Bluetooth is off")
        case let .stopped(stop):
            let word = switch stop {
            case .unknownKey: language.string("unknown key")
            case .badSignature: language.string("invalid signature")
            case .failures: language.string("three failed attempts")
            case .unauthorized: language.string("Bluetooth access denied")
            case .locked: language.string("unlock once after restarting")
            }
            return language.string("Stopped: \(word)")
        }
    }

    private static func board(_ reason: String?, _ language: AppLanguage) -> String {
        switch reason {
        case "no board", "board unplugged": language.string("disconnected")
        case "silent", "serial open timed out", "serial close timed out", "write stalled":
            language.string("no response")
        case "rebooted": language.string("restarted")
        case "receiving snapshot": language.string("reconnecting")
        case "wrong protocol": language.string("incompatible version")
        case "board frame loss", "incomplete snapshot", "invalid snapshot", "receive overflow", "write overflow":
            language.string("data lost")
        case "connection overflow": language.string("too many connections")
        case "kick failed", "board write failed", "serial failure": language.string("connection failed")
        case "identity key unavailable", "enrolment registry unavailable": language.string("keys unavailable")
        case "recorder failure", "subscription failure": language.string("recording interrupted")
        default: language.string("unknown")
        }
    }
}
