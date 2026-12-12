import Foundation

/// The app's words for the climate devices (contract v1.9): temperatures, humidity, the radiator thermostat, the doors
/// and the rooms a sensor can be placed in, in English and German (pure, so the tests can pin both languages). Device
/// names come from flatd; room ids are named here for the ones the app knows, else shown as flatd wrote them.
enum ClimateWords {
    // MARK: numbers

    /// "20.4 °C" ("20,4 °C" in German): one decimal, a narrow no-break space before the unit, as the percent has.
    static func temperature(_ celsius: Double, language: AppLanguage = .current) -> String {
        number(celsius, language: language) + "\u{202F}°C"
    }

    /// Home's temperature tile: "Temperature" ("Temperatur").
    static func temperatureTileTitle(language: AppLanguage = .current) -> String {
        language.string("Temperature")
    }

    /// The tile's title where the whole word doesn't fit on one line (the four-tile row of a flatd without tiles):
    /// "Temp.", in both languages.
    static func temperatureTileShortTitle(language: AppLanguage = .current) -> String {
        language.string("Temp.")
    }

    /// VoiceOver's label for the tile, which always says what the tile is: "Temperature, 20.4 °C", or "Temperature,
    /// no place reporting" while no fixed sensor reports.
    static func temperatureTileLabel(_ flat: FlatTemperature?, language: AppLanguage = .current) -> String {
        guard let flat else { return language.string("Temperature, no place reporting") }
        return language.string("Temperature, \(temperature(flat.celsius, language: language))")
    }

    /// "20.4" ("20,4"): the number alone, for the big figures that set the unit apart.
    static func number(_ celsius: Double, language: AppLanguage = .current) -> String {
        celsius.formatted(.number.precision(.fractionLength(1)).locale(language.locale))
    }

    /// A thermostat's target: "21.5 °C", or Off at its frost protection (4 °C).
    static func target(_ celsius: Double, language: AppLanguage = .current) -> String {
        ThermostatTarget.isOff(celsius) ? language.string("Off") : temperature(celsius, language: language)
    }

    /// "48 % humidity".
    static func humidity(_ percent: Int, language: AppLanguage = .current) -> String {
        language.string("\(FlatWords.percent(percent)) humidity")
    }

    // MARK: the flat and its places

    /// Under the flat's temperature: "Mean of 3 places"; "No place reporting" without one.
    static func flatLine(_ temperature: FlatTemperature?, language: AppLanguage = .current) -> String {
        guard let temperature else { return language.string("No place reporting") }
        return temperature.places == 1 ? language.string("From 1 place")
            : language.string("Mean of \(temperature.places) places")
    }

    /// Home's line under the flat's temperature: how it is made, and how many places are offline ("Mean of 2 places ·
    /// 1 offline").
    static func flatSummary(_ temperature: FlatTemperature?, offline: Int, language: AppLanguage = .current) -> String {
        [flatLine(temperature, language: language), offline > 0 ? language.string("\(offline) offline") : nil]
            .compactMap { $0 }.joined(separator: " · ")
    }

    /// "Battery low: Bed, Hall": the sensors whose battery is low, by name; nil when none.
    static func lowBatteryNames(_ names: [String], language: AppLanguage = .current) -> String? {
        names.isEmpty ? nil : language.string("Battery low: \(names.joined(separator: ", "))")
    }

    /// VoiceOver's value for Home's flat temperature, everything the row shows: "20.1 °C, Mean of 2 places · 1 offline,
    /// Battery low: Bed".
    static func flatTemperatureValue(_ temperature: FlatTemperature?, offline: Int, lowBattery: [String],
                                     language: AppLanguage = .current) -> String {
        [temperature.map { self.temperature($0.celsius, language: language) },
         flatSummary(temperature, offline: offline, language: language),
         lowBatteryNames(lowBattery, language: language)]
            .compactMap { $0 }.joined(separator: ", ")
    }

    /// A place's second line: where a movable sensor is, and when it was last seen. Offline it says so first, calmly:
    /// "Offline · last seen 18:40". "Not placed" for a movable sensor without a room.
    static func placeLine(_ sensor: Device, now: Date, language: AppLanguage = .current) -> String {
        let state = sensor.state
        var parts: [String] = []
        if state.isMovable {
            parts.append(sensor.placedRoom.map { roomName($0, language: language) } ?? language.string("Not placed"))
        }
        if !state.isReportedOnline {
            parts.append(language.string("Offline"))
        }
        if let seen = state.sensorLastSeen {
            parts.append(language.string("last seen \(FlatWords.moment(seen, now: now, language: language))"))
        } else if !state.isReportedOnline {
            parts.append(language.string("never seen"))
        }
        return sentenceStart(parts.joined(separator: " · "), language: language)
    }

    /// "Battery low · 14 %", only below 20 % (the owner: battery only when low, not as noise).
    static func lowBattery(_ state: DeviceState, language: AppLanguage = .current) -> String? {
        guard state.hasLowBattery, let battery = state.battery else { return nil }
        return language.string("Battery low · \(FlatWords.percent(Int(battery.rounded())))")
    }

    /// The Climate screen names the room when all contributing readings come from there.
    static func flatRule(_ temperature: FlatTemperature?, language: AppLanguage = .current) -> String {
        guard let room = temperature?.room else { return flatLine(temperature, language: language) }
        if room == "living" { return language.string("Mean of the living-room sensors") }
        return language.string("Mean of sensors in \(roomName(room, language: language))")
    }

    static func placeGroup(_ room: String?, language: AppLanguage = .current) -> String {
        room.map { roomName($0, language: language) } ?? language.string("Not placed")
    }

    // MARK: rooms

    /// A room id as a name: the usual rooms in both languages, any other as flatd wrote it.
    static func roomName(_ id: String, language: AppLanguage = .current) -> String {
        switch id {
        case "living": language.string("Living room")
        case "kitchen": language.string("Kitchen")
        case "hall": language.string("Hall")
        case "bath": language.string("Bathroom")
        case "closet": language.string("Closet")
        case "balcony": language.string("Balcony")
        case "bedroom": language.string("Bedroom")
        default:
            id.replacingOccurrences(of: "_", with: " ").prefix(1).uppercased(with: language.locale)
                + id.replacingOccurrences(of: "_", with: " ").dropFirst()
        }
    }

    /// The placing line while flatd has not answered: "Moving to Kitchen…", "Marking as not placed…".
    static func placing(_ room: String?, language: AppLanguage = .current) -> String {
        guard let room else { return language.string("Marking as not placed…") }
        return language.string("Moving to \(roomName(room, language: language))…")
    }

    // MARK: the radiator thermostat

    /// The thermostat's line, from what is on its way to what it does: "Sending 22.0 °C…" (the app's request before
    /// flatd answered), "Setting to 22.0 °C…" (flatd waits for the thermostat), "Heating · valve 40 %", "Valve
    /// closed", "Offline · last seen 18:40".
    static func thermostatStatus(_ state: DeviceState, sending: Double?, now: Date,
                                 language: AppLanguage = .current) -> String {
        guard state.isReportedOnline else {
            guard let seen = state.sensorLastSeen else { return language.string("Offline") }
            return language.string("Offline · last seen \(FlatWords.moment(seen, now: now, language: language))")
        }
        if let sending { return language.string("Sending \(target(sending, language: language))…") }
        if let pending = state.pendingTargetC {
            return ThermostatTarget.isOff(pending) ? language.string("Turning off…")
                : language.string("Setting to \(temperature(pending, language: language))…")
        }
        if let target = state.targetC, ThermostatTarget.isOff(target) {
            return language.string("Off · frost protection")
        }
        guard let valve = state.valvePercent else { return language.string("Valve unknown") }
        return valve > 0 ? language.string("Heating · valve \(FlatWords.percent(valve))")
            : language.string("Valve closed")
    }

    /// Whether the thermostat's line is in the ember: something on its way, or the valve open (heating is "on").
    static func thermostatIsActive(_ state: DeviceState, sending: Double?) -> Bool {
        guard state.isReportedOnline else { return false }
        return sending != nil || state.pendingTargetC != nil || (state.valvePercent ?? 0) > 0
    }

    /// "17.0 °C at the radiator": the thermostat's own reading, which is not the room's.
    static func atRadiator(_ celsius: Double, language: AppLanguage = .current) -> String {
        language.string("\(temperature(celsius, language: language)) at the radiator")
    }

    /// The row's line after flatd gave up on a target: "Didn't take 24.0 °C · still 19.0 °C"; "Didn't turn off" for
    /// frost protection; without the kept target only what was not taken.
    static func targetNotTaken(_ notTaken: TargetNotTaken, language: AppLanguage = .current) -> String {
        let off = ThermostatTarget.isOff(notTaken.asked)
        let asked = temperature(notTaken.asked, language: language)
        guard let still = notTaken.still else {
            return off ? language.string("Didn't turn off") : language.string("Didn't take \(asked)")
        }
        if off { return language.string("Didn't turn off · still \(temperature(still, language: language))") }
        if ThermostatTarget.isOff(still) { return language.string("Didn't take \(asked) · still off") }
        return language.string("Didn't take \(asked) · still \(temperature(still, language: language))")
    }

    /// A 504 for a thermostat: flatd could not reach the gateway, so the target was not sent.
    static func targetNotSent(language: AppLanguage = .current) -> String {
        language.string("The thermostat's gateway didn't answer, so the target wasn't sent. Try again.")
    }

    // MARK: doors

    /// "Closed", "Tilted", "Open", "Offline", "Unknown".
    static func leaf(_ state: DeviceState, language: AppLanguage = .current) -> String {
        guard state.isReportedOnline else { return language.string("Offline") }
        switch state.leaf {
        case .closed: return language.string("Closed")
        case .tilted: return language.string("Tilted")
        case .open: return language.string("Open")
        case nil: return language.string("Unknown")
        }
    }

    /// The Doors heading's figure: "1 open", "2 open", nil while all are closed (or unknown).
    static func openCount(_ contacts: [Device], language: AppLanguage = .current) -> String? {
        let open = contacts.filter { $0.state.isReportedOnline && $0.state.isOpen == true }.count
        return open == 0 ? nil : language.string("\(open) open")
    }

    private static func sentenceStart(_ text: String, language: AppLanguage) -> String {
        text.prefix(1).uppercased(with: language.locale) + text.dropFirst()
    }
}
