import Foundation

enum MotionWords {
    typealias Schedule = MotionLight.Schedule
    typealias Phase = MotionLight.Phase

    struct Conversion {
        let schedule: Schedule
        let droppedDays: [String]
    }

    static func convert(_ schedule: Schedule, to mode: Schedule.Mode) -> Conversion? {
        guard schedule.isEditable, let source = schedule.mode else { return nil }
        let days = Schedule.days
        let plans = Dictionary(uniqueKeysWithValues: mode.planKeys.map { key in
            let firstDay = days.first { mode.plan(for: $0) == key } ?? key
            return (key, schedule.plans[source.plan(for: firstDay)] ?? [])
        })
        let dropped = days.filter {
            (schedule.plans[source.plan(for: $0)] ?? []) != (plans[mode.plan(for: $0)] ?? [])
        }
        return Conversion(schedule: Schedule(mode: mode, plans: plans), droppedDays: dropped)
    }

    static func modeName(_ mode: Schedule.Mode, language: AppLanguage = .current) -> String {
        switch mode {
        case .everyDay: language.string("Every day")
        case .weekdaysWeekend: language.string("Weekdays & weekend")
        case .eachDay: language.string("Each day")
        }
    }

    static func planName(_ key: String, abbreviated: Bool = false, language: AppLanguage = .current) -> String {
        switch key {
        case "every_day": return language.string("Every day")
        case "weekdays": return language.string("Weekdays")
        case "weekend": return language.string("Weekend")
        default:
            guard let index = Schedule.days.firstIndex(of: key) else { return key }
            var calendar = Calendar(identifier: .gregorian)
            calendar.locale = language.locale
            let names = abbreviated ? calendar.shortWeekdaySymbols : calendar.weekdaySymbols
            return names[(index + 1) % 7]
        }
    }

    static func conversionMessage(_ conversion: Conversion, language: AppLanguage = .current) -> String {
        guard !conversion.droppedDays.isEmpty else { return language.string("Save this schedule?") }
        let days = conversion.droppedDays.map { planName($0, language: language) }.joined(separator: ", ")
        return language.string("These days lose their own phases: \(days).")
    }

    static func problem(_ problem: MotionLight.Problem, in schedule: Schedule,
                        language: AppLanguage = .current) -> String {
        let plan = problem.plan.map { planName($0, language: language) } ?? language.string("This plan")
        let name = phaseName(plan: problem.plan, index: problem.phase, in: schedule, language: language)
        switch problem.kind {
        case "overlap":
            guard let other = problem.other else { return language.string("\(name): The times overlap.") }
            let otherName = phaseName(plan: other.plan, index: other.phase, in: schedule, language: language)
            let day = planName(other.plan, language: language)
            return language.string("\(name): Overlaps \(otherName) (\(day)).")
        case "same_times": return language.string("\(name): Start and end are the same.")
        case "time": return language.string("\(name): Use a time from 00:00 to 23:59.")
        case "name": return language.string("\(name): Use a name with 1 to 40 characters.")
        case "brightness": return language.string("\(name): Brightness must be 1 to 100 percent.")
        case "stay_on": return language.string("\(name): Stay-on time must be 0 to 3600 seconds.")
        case "too_many": return language.string("\(plan): Use at most 8 phases.")
        case "mode": return language.string("Choose a schedule mode.")
        case "field":
            if problem.phase != nil { return language.string("\(name): A field is missing or invalid.") }
            return language.string("A schedule field is missing or invalid.")
        default: return language.string("The schedule could not be saved.")
        }
    }

    private static func phaseName(plan: String?, index: Int?, in schedule: Schedule, language: AppLanguage) -> String {
        guard let index, (0..<Int.max).contains(index) else { return language.string("This phase") }
        if let plan, let phase = schedule.phase(plan: plan, index: index), !phase.name.isEmpty { return phase.name }
        return language.string("Phase \(index + 1)")
    }

    static func lightStatus(_ state: DeviceState, motion: MotionLight?, now: Date, timeZone: TimeZone = .current,
                            language: AppLanguage = .current) -> String {
        guard state.online else { return language.string("Offline") }
        if state.on == true {
            if motion?.heldBy == .motion { return language.string("On · motion") }
            if let end = visibleOffTime(state.offAt, now: now, timeZone: timeZone, language: language) {
                return language.string("On · off at \(end)")
            }
            if motion?.heldBy == .manual { return language.string("On · until you switch it off") }
            return language.string("On")
        }
        guard let motion else { return language.string("Off") }
        guard motion.enabled, motion.activePhase?.motion != false else {
            return language.string("Off · motion off")
        }
        if motion.activePhase != nil, let until = motion.now?.until {
            return language.string("Off · motion until \(clock(until, timeZone: timeZone, language: language))")
        }
        if motion.now?.phase == nil, let start = motionResumes(motion, timeZone: timeZone) {
            return language.string("Off · motion from \(clock(start, timeZone: timeZone, language: language))")
        }
        return language.string("Off")
    }

    /// When motion next switches the light on, where that is known: between phases, or in a phase in which motion does
    /// nothing, `now.until` is only the next boundary, so it counts only when the phase that starts then (in the plan of
    /// that day: tomorrow's past midnight) has motion on. nil while motion is off altogether, inside a phase with motion,
    /// in a phase the app can't find, or when nothing with motion starts at `now.until`.
    static func motionResumes(_ light: MotionLight, timeZone: TimeZone = .current) -> Date? {
        guard light.enabled, light.activePhase?.motion != true, let until = light.now?.until,
              let mode = light.schedule.mode else { return nil }
        // flatd names a phase the shown schedule doesn't have: what comes next is unknown.
        if light.activePhase == nil, light.now?.phase != nil { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let starting = minuteOfDay(until, calendar: calendar)
        let phases = light.schedule.plans[todayPlan(mode, now: until, calendar: calendar)] ?? []
        return phases.contains { minute($0.from) == starting && $0.motion } ? until : nil
    }

    /// The value on Home's Motion link, in a few words: "Night until 06:00"; "Off until 17:00" between phases or in a
    /// phase without motion, when a phase with motion starts then (`motionResumes`), else "Off"; "Off" while motion is
    /// switched off; "Problem" while flatd can't use its settings. nil when there is nothing short to say (no phases, or
    /// a phase the app can't find).
    static func linkValue(_ light: MotionLight, timeZone: TimeZone = .current,
                          language: AppLanguage = .current) -> String? {
        guard light.error == nil else { return language.string("Problem") }
        guard light.enabled else { return language.string("Off") }
        if let phase = light.activePhase, phase.motion {
            guard let until = light.now?.until else { return phase.name }
            return language.string("\(phase.name) until \(clock(until, timeZone: timeZone, language: language))")
        }
        if light.activePhase == nil, light.now?.phase != nil || light.now?.until == nil { return nil }
        guard let start = motionResumes(light, timeZone: timeZone) else { return language.string("Off") }
        return language.string("Off until \(clock(start, timeZone: timeZone, language: language))")
    }

    /// The Now card's big line: the phase's name, or where the plan stands without one.
    static func nowTitle(_ light: MotionLight, language: AppLanguage = .current) -> String {
        if let phase = light.activePhase { return phase.name }
        if light.now?.phase != nil { return language.string("Current phase unknown") }
        return language.string("Between phases")
    }

    /// Under the Now card's big line between phases: until when motion does nothing, only when a phase with motion starts
    /// then (`motionResumes`); nil otherwise, and always while motion is switched off.
    static func nowWait(_ light: MotionLight, timeZone: TimeZone = .current,
                        language: AppLanguage = .current) -> String? {
        guard light.activePhase == nil, light.now?.phase == nil,
              let start = motionResumes(light, timeZone: timeZone) else { return nil }
        return language.string("Motion does nothing until \(clock(start, timeZone: timeZone, language: language))")
    }

    /// A phase in one line, for VoiceOver and the Now card: "Evening · 17:00–21:00 · 10 % · stays on for 30 s · only when
    /// dark", or "Night · 21:00–06:00 · Motion off" for a phase in which motion does nothing.
    static func phaseSummary(_ phase: Phase, language: AppLanguage = .current) -> String {
        guard phase.motion else {
            return [phase.name, period(phase), language.string("Motion off")].joined(separator: " · ")
        }
        let brightness = FlatWords.percent(phase.brightness)
        let stayOn = stayOnName(phase.stayOn, language: language)
        let summary = language.string("\(phase.name) · \(period(phase)) · \(brightness) · stays on for \(stayOn)")
        return phase.onlyWhenDark ? summary + " · " + language.string("only when dark") : summary
    }

    static func holder(_ light: MotionLight, language: AppLanguage = .current) -> String {
        switch light.heldBy {
        case .motion: language.string("Switched on by motion")
        case .manual: language.string("Switched on manually")
        case .unknown: language.string("Unknown")
        case nil: language.string("No one is holding the light on")
        }
    }

    static func nowLine(_ light: MotionLight, timeZone: TimeZone = .current,
                        language: AppLanguage = .current) -> String {
        if let phase = light.activePhase { return phaseSummary(phase, language: language) }
        if light.now?.phase != nil { return language.string("Current phase unknown") }
        guard let start = motionResumes(light, timeZone: timeZone) else { return language.string("Between phases") }
        let time = clock(start, timeZone: timeZone, language: language)
        return language.string("Between phases: motion does nothing until \(time)")
    }

    static func sensorStatus(_ state: DeviceState?, language: AppLanguage = .current) -> String? {
        guard state?.online == true else { return language.string("Offline") }
        return nil
    }

    static func sensorLightName(_ level: SensorLightLevel?, language: AppLanguage = .current) -> String {
        switch level {
        case .dark: language.string("Dark")
        case .twilight: language.string("Twilight")
        case .bright: language.string("Bright")
        case nil: language.string("Unknown")
        }
    }

    static func batteryReading(_ battery: Double?, language: AppLanguage = .current) -> String {
        guard let battery else { return language.string("Unknown") }
        return battery.formatted(.number.locale(language.locale)) + "\u{202F}%"
    }

    static func signalReading(_ rssi: Double?, language: AppLanguage = .current) -> String {
        guard let rssi else { return language.string("Unknown") }
        return language.string("\(rssi.formatted(.number.locale(language.locale))) dBm")
    }

    static func visibleOffTime(_ date: Date?, now: Date, timeZone: TimeZone = .current,
                               language: AppLanguage = .current) -> String? {
        guard let date, date > now, date.timeIntervalSince(now) < 12 * 3600 else { return nil }
        return clock(date, timeZone: timeZone, language: language)
    }

    static func clock(_ date: Date, timeZone: TimeZone = .current, language: AppLanguage = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = language.locale
        formatter.timeZone = timeZone
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }

    static func brightness(at position: Double) -> Int {
        let position = min(1, max(0, position))
        if position <= 1.0 / 3 { return Int((1 + position * 27).rounded()) }
        return Int((10 + (position - 1.0 / 3) * 135).rounded())
    }

    static func position(for brightness: Int) -> Double {
        let brightness = min(100, max(1, brightness))
        if brightness <= 10 { return Double(brightness - 1) / 27 }
        return 1.0 / 3 + Double(brightness - 10) / 135
    }

    private static let standardStayOnChoices = [0, 15, 30, 60, 120, 300, 600]

    static func stayOnChoices(including stored: Int) -> [Int] {
        standardStayOnChoices.contains(stored) ? standardStayOnChoices : (standardStayOnChoices + [stored]).sorted()
    }

    static func stayOnName(_ seconds: Int, language: AppLanguage = .current) -> String {
        if seconds >= 60, standardStayOnChoices.contains(seconds) { return language.string("\(seconds / 60) min") }
        return language.string("\(seconds) s")
    }

    /// One piece of the 24-hour bar, in minutes of the day, and the phase it draws (`plan` and `phase`, its index there).
    /// A phase of the bar's own plan that crosses midnight runs to the end of the bar. A morning part (`carriesOver`,
    /// 00:00 to its end, drawn quieter) is a phase the day before started, from that day's plan: a phase belongs to the
    /// day it starts on.
    struct Segment: Identifiable, Equatable {
        let plan: String
        let phase: Int
        let start: Int
        let end: Int
        var carriesOver = false
        /// A phase crossing midnight whose morning is not on this bar: where it ends the next day ("06:00").
        var endsNextDay: String? = nil

        var id: String { "\(plan)/\(phase)" + (carriesOver ? "/morning" : "") }
    }

    /// The pieces of `plan`'s bar in the order of the day: first the morning parts of the previous day's crossing phases
    /// (`morningPlan`), then the plan's own phases. A broken or empty phase has no piece. flatd checks each day against
    /// the previous day's crossing phases, so a morning part never lies over a phase of the day's own.
    static func segments(_ schedule: Schedule, plan: String) -> [Segment] {
        let before = morningPlan(before: plan, mode: schedule.mode)
        let mornings = before.map { previous in
            (schedule.plans[previous] ?? []).enumerated().compactMap { index, phase -> Segment? in
                guard let start = minute(phase.from), let end = minute(phase.to), 0 < end, end < start else { return nil }
                return Segment(plan: previous, phase: index, start: 0, end: end, carriesOver: true)
            }
        } ?? []
        let own = (schedule.plans[plan] ?? []).enumerated().compactMap { index, phase -> Segment? in
            guard let start = minute(phase.from), let end = minute(phase.to), start != end else { return nil }
            guard end < start else { return Segment(plan: plan, phase: index, start: start, end: end) }
            // Its morning is on this bar only when the next day has the same plan (every day); ending at 00:00 has none.
            let label = end == 0 || before == plan ? nil : phase.to
            return Segment(plan: plan, phase: index, start: start, end: 1440, endsNextDay: label)
        }
        return (mornings + own).sorted {
            ($0.start, $0.end, $0.carriesOver ? 0 : 1) < ($1.start, $1.end, $1.carriesOver ? 0 : 1)
        }
    }

    /// The plan whose crossing phases fill the morning of `plan`'s day: the same plan every day, the day before in each
    /// day's own plan (Monday's morning is Sunday's night). nil for weekdays & weekend, whose bars stand for days with
    /// different nights before them (Monday follows the weekend, Saturday a weekday), and for a mode the app doesn't know.
    static func morningPlan(before plan: String, mode: Schedule.Mode?) -> String? {
        switch mode {
        case .everyDay?:
            return plan == "every_day" ? plan : nil
        case .eachDay?:
            guard let index = Schedule.days.firstIndex(of: plan) else { return nil }
            return Schedule.days[(index + 6) % 7]
        case .weekdaysWeekend?, nil:
            return nil
        }
    }

    /// The 24-hour bar for VoiceOver in one line: its pieces in order with their times, a morning part as "until 06:00,
    /// from the night before", and "Now:" before the piece the mark of now is in.
    static func barSummary(_ segments: [Segment], in schedule: Schedule, nowMinute: Int?,
                           language: AppLanguage = .current) -> String {
        let pieces = segments.compactMap { segment -> String? in
            guard let phase = schedule.phase(plan: segment.plan, index: segment.phase) else { return nil }
            let piece = segment.carriesOver
                ? language.string("\(phase.name), until \(phase.to), from the night before")
                : phase.name + ", " + period(phase)
            guard let nowMinute, segment.start <= nowMinute, nowMinute < segment.end else { return piece }
            return language.string("Now: \(piece)")
        }
        guard !pieces.isEmpty else { return language.string("No phases") }
        return pieces.joined(separator: ". ")
    }

    /// The plan that holds today in this mode ("tue", "weekdays", "every_day"), in the phone's calendar.
    static func todayPlan(_ mode: Schedule.Mode, now: Date, calendar: Calendar = .current) -> String {
        // Calendar weekdays count from Sunday (1); the schedule's days from Monday.
        let day = Schedule.days[(calendar.component(.weekday, from: now) + 5) % 7]
        return mode.plan(for: day)
    }

    /// The plan the Motion screen shows: the day picked, else today's (so it follows the clock past midnight), else the
    /// first of `keys`. nil without plans.
    static func shownPlan(chosen: String?, keys: [String], mode: Schedule.Mode?, now: Date,
                          calendar: Calendar = .current) -> String? {
        let today = mode.map { todayPlan($0, now: now, calendar: calendar) }
        return [chosen, today].compactMap { $0 }.first { keys.contains($0) } ?? keys.first
    }

    /// Where the mark of now goes on `plan`'s bar: the minute of the day when `plan` holds today, nil on another day's
    /// bar. From the same moment as `shownPlan`, so at 00:00 the mark moves to the new day's bar by the clock alone. A
    /// night that started yesterday still runs in the morning part of today's bar, as on the Now card.
    static func nowMinute(on plan: String, mode: Schedule.Mode?, now: Date, calendar: Calendar = .current) -> Int? {
        guard let mode, todayPlan(mode, now: now, calendar: calendar) == plan else { return nil }
        return minuteOfDay(now, calendar: calendar)
    }

    /// The minute of the day for the bar's mark of now.
    static func minuteOfDay(_ date: Date, calendar: Calendar = .current) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    static func period(_ phase: Phase) -> String { "\(phase.from)–\(phase.to)" }

    static func wheelTime(_ text: String) -> Date {
        // A fixed date and zone keep the wheels independent of daylight-saving changes.
        Date(timeIntervalSince1970: Double(minute(text) ?? 0) * 60)
    }

    static func minute(_ text: String) -> Int? {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, parts.allSatisfy({ $0.count == 2 }), let hour = Int(parts[0]),
              let minute = Int(parts[1]), (0..<24).contains(hour), (0..<60).contains(minute) else { return nil }
        return hour * 60 + minute
    }
}
