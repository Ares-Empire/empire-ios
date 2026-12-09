import Foundation

/// A Turn on that flatd answered with what isn't watched (a door open or offline): asked as "Arm anyway?".
struct AlarmArmConfirmation: Equatable {
    let items: [FlatAlarm.Item]
    /// It was Arm now (arms at once) rather than Turn on.
    let now: Bool
    let message: String?
}

/// The alarm's words on Home, in English and German (pure, so tests pin both languages). Design 423, decision 11
/// (owner, 2026-12-09): "Alarm system off", "Arming: close the front door", "Armed since 14:02", "Front door opened: turn
/// off within 1:15", "ALARM 22:31: front door", and never the last known state while there is no connection.
enum AlarmWords {
    /// The card's main line. `live`: the app hears flatd now; otherwise the state is unknown, whatever was last seen.
    static func title(_ alarm: FlatAlarm, live: Bool, names: (String) -> String?, now: Date,
                      language: AppLanguage = .current) -> String {
        guard live else { return language.string("Alarm: unknown (no connection)") }
        switch alarm.state {
        case .off: return language.string("Alarm system off")
        case .exiting: return language.string("Arming: close the front door")
        case .armed:
            guard let since = alarm.since else { return language.string("Armed") }
            return language.string("Armed since \(time(since, language: language))")
        case .entry:
            let door = causeName(alarm, names: names, language: language)
            guard let deadline = alarm.deadline else { return language.string("\(door) opened: turn off now") }
            return language.string("\(door) opened: turn off within \(countdown(until: deadline, now: now))")
        case .alarm:
            let door = causeName(alarm, names: names, language: language)
            guard let at = alarm.cause?.at ?? alarm.since else { return language.string("ALARM: \(door)") }
            return language.string("ALARM \(time(at, language: language)): \(door)")
        case .unknown: return language.string("Alarm: unknown")
        }
    }

    /// What is left of the entry grace: "1:15", "0:09", never below "0:00" (seconds rounded up, so it reads 0:00 only
    /// once the time is up).
    static func countdown(until deadline: Date, now: Date) -> String {
        let seconds = max(0, Int(deadline.timeIntervalSince(now).rounded(.up)))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    /// Under "Armed since …": what isn't watched and whether alerts reach the iPhone away from home
    /// ("Not watched: Balcony door · No remote alerts"); nil when all is well.
    static func armedDetails(_ alarm: FlatAlarm, names: (String) -> String?,
                             language: AppLanguage = .current) -> String? {
        guard alarm.state == .armed else { return nil }
        var parts: [String] = []
        if !alarm.unwatched.isEmpty {
            let list = alarm.unwatched.map { name($0, names: names, language: language) }.joined(separator: ", ")
            parts.append(language.string("Not watched: \(list)"))
        }
        if alarm.report.ok == false { parts.append(language.string("No remote alerts")) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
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
            return language.string("\(door): \(reasonWord(reason, language: language))")
        }
        return (lines + [language.string("These aren't watched while the alarm is on.")]).joined(separator: "\n")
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
