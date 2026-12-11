import Foundation

/// A request to arm that needs confirmation of unwatched contacts.
nonisolated struct AlarmArmConfirmation: Equatable, Sendable {
    let items: [FlatAlarm.Item]
    let mode: AlarmArmMode
    let message: String?
    /// Where the stream stood for the alarm when flatd refused: any alarm event or snapshot since makes it out of date.
    var stamp = FlatStore.Stamp(snapshots: 0, revision: 0)
    /// When it was asked (the store's clock): the question holds for `lifetime`, then it closes by itself.
    var askedAt = ContinuousClock.now

    static let lifetime = Duration.seconds(60)

    func isFresh(at now: ContinuousClock.Instant) -> Bool { now >= askedAt && now < askedAt + Self.lifetime }
}

/// Why a disarm the owner confirmed is not sent after all: the alarm is not the one they were asked about.
enum AlarmDisarmHold: Equatable {
    /// The app no longer hears flatd live.
    case noConnection
    /// Another state, or the same state started anew (a different `since`), or nothing left to turn off.
    case changed

    /// After Face ID or the passcode, and again just before it is sent (design 423, decision 5; review #4): the disarm
    /// goes only while the link is live and the alarm is still the one asked about (`asked`): the same state with the
    /// same `since`, one that needs the owner to turn it off. nil: send it.
    static func check(asked: FlatAlarm, now current: FlatAlarm?, live: Bool) -> AlarmDisarmHold? {
        guard live else { return .noConnection }
        guard let current, current.state == asked.state, current.since == asked.since,
              current.sinceMicroseconds == asked.sinceMicroseconds,
              current.state.needsOwnerToTurnOff else { return .changed }
        return nil
    }

    static func check(challenge: TurnOffChallenge, asked: FlatAlarm, now current: FlatAlarm?,
                      live: Bool) -> AlarmDisarmHold? {
        guard live else { return .noConnection }
        guard let current, challenge.matches(asked), challenge.matches(current) else { return .changed }
        return nil
    }
}

nonisolated enum AlarmAction: Equatable, Sendable {
    case turnOn, turnOnAway, stayHome, switchToAway, cancel, turnOff, acknowledge

    var armMode: AlarmArmMode? {
        switch self {
        case .turnOn: .leave
        case .turnOnAway, .switchToAway: .away
        case .stayHome: .home
        case .cancel, .turnOff, .acknowledge: nil
        }
    }

    var needsHome: Bool { armMode == nil }

    func title(language: AppLanguage = .current) -> String {
        switch self {
        case .turnOn: language.string("Turn on")
        case .turnOnAway: language.string("Turn on (away)")
        case .stayHome: language.string("Staying home")
        case .switchToAway: language.string("Switch to away")
        case .cancel: language.string("Cancel")
        case .turnOff: language.string("Turn off")
        case .acknowledge: language.string("It was me: turn off")
        }
    }
}

/// The alarm card's words and available actions, in English and German.
enum AlarmWords {
    static func actions(_ alarm: FlatAlarm, route: HomeRoute?) -> [AlarmAction] {
        switch alarm.state {
        case .off: [route == .remote ? .turnOnAway : .turnOn]
        case .exiting: [.stayHome, .cancel]
        case .armed where alarm.mode == .home && (alarm.armedBy == .exitTimeout || route == .remote):
            [.switchToAway, .turnOff]
        case .armed, .unknown: [.turnOff]
        case .entry, .alarm: [.acknowledge]
        }
    }

    static func modeDetails(_ alarm: FlatAlarm, language: AppLanguage = .current) -> String? {
        if alarm.state == .exiting, alarm.next == .home, let deadline = alarm.deadline {
            return language.string("Home mode at \(time(deadline, language: language)) if it stays shut")
        }
        guard alarm.state == .armed, alarm.mode == .home, alarm.armedBy != .exitTimeout else { return nil }
        // TODO(api): Name the logged doors once flatd exposes which contacts have that role.
        return language.string("Entry doors watched. Other alarm doors only logged.")
    }

    /// The card's main line. `live`: the app hears flatd now; otherwise the state is unknown, whatever was last seen.
    static func title(_ alarm: FlatAlarm, live: Bool, names: (String) -> String?, now: Date,
                      language: AppLanguage = .current) -> String {
        guard live else { return language.string("Alarm: unknown (no connection)") }
        switch alarm.state {
        case .off: return language.string("Alarm system off")
        case .exiting:
            switch alarm.next {
            case .home: return language.string("Leaving: open and close the front door")
            case .away:
                if let deadline = alarm.deadline {
                    return language.string("Leaving: armed away at \(time(deadline, language: language))")
                }
            case .alarm, nil: break
            }
            return alarm.reportsNext ? language.string("Leaving: close the front door")
                : language.string("Arming: close the front door")
        case .armed:
            if alarm.mode == .home {
                guard let since = alarm.since else { return language.string("Home mode on") }
                let clock = time(since, language: language)
                if alarm.armedBy == .exitTimeout {
                    return language.string("Home mode since \(clock): the front door didn't open")
                }
                return language.string("Home mode since \(clock)")
            }
            guard let since = alarm.since else { return language.string("Armed") }
            return language.string("Armed since \(time(since, language: language))")
        case .entry:
            let door = causeName(alarm, names: names, language: language)
            let left = alarm.deadline.map { countdown(until: $0, now: now) }
            guard let cause = alarm.cause, cause.isLateReport else {
                guard let left else { return language.string("\(door) opened: turn off now") }
                return language.string("\(door) opened: turn off within \(left)")
            }
            // flatd heard of the opening late (its radio frame came out of order, after arming): a real opening, said
            // with the time the door opened (`cause.at`), not when flatd heard of it.
            guard let at = cause.at else {
                guard let left else { return language.string("\(door) opened (reported late): turn off now") }
                return language.string("\(door) opened (reported late): turn off within \(left)")
            }
            let opened = time(at, language: language)
            guard let left else { return language.string("\(door) opened \(opened) (reported late): turn off now") }
            return language.string("\(door) opened \(opened) (reported late): turn off within \(left)")
        case .alarm:
            let door = causeName(alarm, names: names, language: language)
            let late = alarm.cause?.isLateReport == true
            guard let at = alarm.cause?.at ?? alarm.since else {
                return late ? language.string("ALARM: \(door) (reported late)") : language.string("ALARM: \(door)")
            }
            let clock = time(at, language: language)
            return late ? language.string("ALARM \(clock): \(door) (reported late)")
                : language.string("ALARM \(clock): \(door)")
        case .unknown: return language.string("Alarm: unknown")
        }
    }

    /// What is left of the entry grace: "1:15", "0:09", never below "0:00" (seconds rounded up, so it reads 0:00 only
    /// once the time is up).
    static func countdown(until deadline: Date, now: Date) -> String {
        let seconds = max(0, Int(deadline.timeIntervalSince(now).rounded(.up)))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    /// Under "Armed since …": what isn't watched and whether alerts reach the iPhone away from home ("Not watched:
    /// Balcony door", "No remote alerts", one per line; design 423, decision 3); nil when all is well. While arming only
    /// "No remote alerts", so the person learns it before leaving (flatd's list of what isn't watched changes then as
    /// the front door opens and closes on the way out).
    static func coverageDetails(_ alarm: FlatAlarm, names: (String) -> String?,
                                language: AppLanguage = .current) -> String? {
        guard alarm.state == .armed || alarm.state == .exiting else { return nil }
        var parts: [String] = []
        if alarm.state == .armed, !alarm.unwatched.isEmpty {
            let list = alarm.unwatched.map { name($0, names: names, language: language) }.joined(separator: ", ")
            parts.append(language.string("Not watched: \(list)"))
        }
        if alarm.report.ok == false { parts.append(language.string("No remote alerts")) }
        return parts.isEmpty ? nil : parts.joined(separator: "\n")
    }

    /// Watched doors flatd lost while armed: "Offline: Front door"; nil when none.
    static func trouble(_ alarm: FlatAlarm, names: (String) -> String?, language: AppLanguage = .current) -> String? {
        guard alarm.state.isOn, !alarm.trouble.isEmpty else { return nil }
        let list = alarm.trouble.map { name($0, names: names, language: language) }.joined(separator: ", ")
        return language.string("Offline: \(list)")
    }

    // MARK: arming anyway

    static func armAnywayTitle(language: AppLanguage = .current) -> String { language.string("Arm anyway?") }

    /// One line per door and why ("Balcony door: open"), then what arming means for them. A reason flatd did not give
    /// is taken from the door's state as the app has it.
    static func armAnywayMessage(_ confirmation: AlarmArmConfirmation, names: (String) -> String?,
                                 reasons: (String) -> String?, language: AppLanguage = .current) -> String {
        let lines = confirmation.items.map { item in
            let door = name(item, names: names, language: language)
            guard let reason = item.reason ?? item.id.flatMap(reasons) else { return door }
            return door + ": " + reasonWord(reason, language: language)
        }
        return (lines + [language.string("Not watched while the alarm is on.")]).joined(separator: "\n")
    }

    static func reasonWord(_ reason: String, language: AppLanguage = .current) -> String {
        switch reason {
        case "open": language.string("open")
        case "offline": language.string("offline")
        default: reason
        }
    }

    // MARK: turning off

    /// The reason iOS shows under Face ID or above the passcode (design 423, decision 5).
    static func ownerCheckReason(language: AppLanguage = .current) -> String {
        language.string("Switch the alarm off")
    }

    static func offNeedsHome(language: AppLanguage = .current) -> String {
        language.string("Turning off works on the home Wi-Fi")
    }

    static func ownerCheckUnavailable(language: AppLanguage = .current) -> String {
        language.string("Set a passcode on your iPhone to turn the alarm off here.")
    }

    /// iOS could not ask for Face ID or the passcode just now (`OwnerCheck.notNow`).
    static func ownerCheckNotNow(language: AppLanguage = .current) -> String {
        language.string("Face ID and the passcode aren't available right now. Try again.")
    }

    /// After Face ID or the passcode, the alarm was no longer the one the person turned off (`AlarmDisarmHold`).
    static func disarmHeld(_ hold: AlarmDisarmHold, language: AppLanguage = .current) -> String {
        switch hold {
        case .noConnection: language.string("No connection to the flat service, so nothing was sent.")
        case .changed: language.string("The alarm changed meanwhile, so nothing was sent.")
        }
    }

    /// Cancel while arming came after arming had ended (flatd's 409): the card shows what flatd has now.
    static func armingAlreadyEnded(language: AppLanguage = .current) -> String {
        language.string("Arming had already ended, so nothing was cancelled.")
    }

    // MARK: pieces

    /// A door's name: flatd's in the alarm, else the one the app knows for its id, else the id; "a door" without either.
    static func name(_ item: FlatAlarm.Item, names: (String) -> String?, language: AppLanguage = .current) -> String {
        if let label = item.label { return label }
        if let id = item.id { return names(id) ?? id }
        return language.string("A door")
    }

    private static func causeName(_ alarm: FlatAlarm, names: (String) -> String?, language: AppLanguage) -> String {
        alarm.cause.map { name($0, names: names, language: language) } ?? language.string("A door")
    }

    /// "14:02" (24-hour in both languages, as `FlatWords.since`).
    private static func time(_ date: Date, language: AppLanguage) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: language.locale))
    }
}
