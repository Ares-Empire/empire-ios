import Foundation

// flatd's climate devices (contract v1.9): temperature and humidity sensors (`ht`), radiator thermostats (`trv`) and
// door and window contacts (`contact`). The app keeps only a device's `id, kind, label, default_label, room, controls,
// levels, state`, and the contract puts everything a client needs in `state` or `room`; these are the read-only
// accessors for it, kept together here. Read leniently, as the rest of the state is: a missing or odd field is nil,
// an unknown word falls back on what can still be read. Nothing here names a device, a room or the flat.

nonisolated extension Device {
    /// A temperature and humidity sensor (`ht`).
    var isClimateSensor: Bool { kind == .other("ht") }
    /// A radiator thermostat (`trv`).
    var isThermostat: Bool { kind == .other("trv") }
    /// A door or window contact (`contact`).
    var isContact: Bool { kind == .other("contact") }
    /// One of the three kinds above: they have their own places on Home, never under More.
    var isClimate: Bool { isClimateSensor || isThermostat || isContact }

    /// Where the device is: the state's `room` when the state carries the field (a movable sensor's placement, `null`
    /// for "not placed", follows the state events), else the device's own `room` from flatd's config.
    var placedRoom: String? {
        guard let value = state.fields["room"] else { return room }
        if case let .string(room) = value, !room.isEmpty { return room }
        return nil
    }

    /// A movable sensor that is not placed: listed, but left out of room views.
    var isUnplaced: Bool { state.isMovable && placedRoom == nil }
}

nonisolated extension DeviceState {
    // MARK: temperature and humidity sensors (`ht`)

    /// The air temperature at the sensor, °C (0.1 °C resolution).
    var temperatureC: Double? { climateNumber("temp_c") }
    /// Relative humidity, whole percent.
    var humidityPercent: Int? {
        guard let value = climateNumber("humidity_pct"), (0...100).contains(value) else { return nil }
        return Int(value.rounded())
    }
    /// A sensor that can be placed in a room (`PATCH {"room": …}`); today only the mobile one.
    var isMovable: Bool { if case .bool(true)? = fields["movable"] { true } else { false } }
    /// The rooms a movable sensor can be placed in, in flatd's order (room ids, named by the app).
    var roomChoices: [String] {
        guard case let .array(values)? = fields["room_choices"] else { return [] }
        return values.compactMap { if case let .string(room) = $0, !room.isEmpty { room } else { nil } }
    }
    /// Since when the sensor is where it is.
    var roomSince: Date? { climateDate("room_since") }
    /// The placement's optional note.
    var roomNote: String? {
        if case let .string(note)? = fields["room_note"], !note.isEmpty { note } else { nil }
    }

    // MARK: radiator thermostats (`trv`)

    /// The target the thermostat last reported, °C. 4 °C is its frost protection, shown as Off.
    var targetC: Double? { climateNumber("target_c") }
    /// A target flatd sent that the thermostat has not reported yet: shown as on its way, never as done.
    var pendingTargetC: Double? { climateNumber("pending_target_c") }
    /// The temperature the thermostat measures at the radiator valve (not the room's).
    var radiatorC: Double? { climateNumber("current_c") }
    /// How far the valve is open, 0…100.
    var valvePercent: Int? {
        guard let value = climateNumber("valve_pct") else { return nil }
        return Int(min(100, max(0, value.rounded())))
    }
    /// The limits flatd accepts and the step of − and +, from the state (contract defaults when absent).
    var targetRange: ClosedRange<Double> {
        let low = climateNumber("target_min_c") ?? ThermostatTarget.off
        let high = climateNumber("target_max_c") ?? 30
        return low <= high ? low...high : ThermostatTarget.off...30
    }
    var targetStep: Double {
        guard let step = climateNumber("target_step_c"), step >= 0.1 else { return 0.5 }
        return step
    }

    // MARK: door and window contacts (`contact`)

    /// Open or tilted (the magnet away from the sensor); nil when unknown.
    var isOpen: Bool? { if case let .bool(open)? = fields["open"] { open } else { nil } }
    /// Closed, tilted or open; from `open` alone when flatd's word is missing or new.
    var leaf: DoorLeaf? {
        if case let .string(word)? = fields["leaf"], let leaf = DoorLeaf(rawValue: word) { return leaf }
        return isOpen.map { $0 ? .open : .closed }
    }
    var tiltDegrees: Double? { climateNumber("tilt_deg") }
    var illuminanceLux: Double? { climateNumber("illuminance_lux") }

    // MARK: helpers

    private func climateNumber(_ key: String) -> Double? {
        guard case let .number(value)? = fields[key], value.isFinite else { return nil }
        return value
    }

    private func climateDate(_ key: String) -> Date? {
        if case let .string(value)? = fields[key] { FlatdDate.parse(value) } else { nil }
    }
}

/// A door's or window's sash, as flatd reads it from its contact (the words of `flat.json`'s `leaf.usual_state`).
nonisolated enum DoorLeaf: String, Equatable, Sendable {
    case closed, tilted, open
}

/// The flat's one temperature, the rule both clients share (contract v1.9, "BLU devices in Arestia and the 3D viewer"):
/// the mean of `temp_c` of every `ht` sensor that is online and not movable, rounded to 0.1 °C; none without one.
nonisolated struct FlatTemperature: Equatable, Sendable {
    let celsius: Double
    /// How many sensors the mean is of.
    let places: Int

    init?(_ devices: [Device]) {
        let readings = devices.compactMap { device -> Double? in
            guard device.isClimateSensor, device.state.online, !device.state.isMovable else { return nil }
            return device.state.temperatureC
        }
        guard !readings.isEmpty else { return nil }
        celsius = (readings.reduce(0, +) / Double(readings.count) * 10).rounded() / 10
        places = readings.count
    }
}

/// A thermostat's target as the − and + step it, and the body that sets it (`POST /api/devices/trv:<id>` with exactly
/// `{"target_c": n}`). Worked in tenths, so 0.5 steps never drift; a target set elsewhere off the grid (21.3, Claude)
/// steps onto it (+ 21.5, − 21.0).
nonisolated enum ThermostatTarget {
    /// The thermostat's frost protection, which clients show as Off.
    static let off = 4.0

    static func isOff(_ celsius: Double) -> Bool { (celsius * 10).rounded() <= off * 10 }

    /// One step up (`up`) or down from `celsius`, onto the step's grid and inside the range.
    static func stepped(_ celsius: Double, up: Bool, step: Double, range: ClosedRange<Double>) -> Double {
        let value = Int((celsius * 10).rounded())
        let grid = max(1, Int((step * 10).rounded()))
        let next: Int
        if up {
            next = (value.floorDivided(by: grid) + 1) * grid
        } else {
            next = value.isMultiple(of: grid) ? value - grid : value.floorDivided(by: grid) * grid
        }
        let low = Int((range.lowerBound * 10).rounded()), high = Int((range.upperBound * 10).rounded())
        return Double(min(high, max(low, next))) / 10
    }

    /// The command's body, the target rounded to the 0.1 °C flatd accepts.
    static func body(_ celsius: Double) -> Data {
        let tenths = (celsius * 10).rounded() / 10
        return (try? JSONEncoder().encode(["target_c": tenths])) ?? Data()
    }
}

private extension Int {
    /// Division rounding towards minus infinity (Swift's `/` rounds towards zero).
    nonisolated func floorDivided(by divisor: Int) -> Int {
        let quotient = self / divisor
        return (self % divisor != 0 && (self < 0) != (divisor < 0)) ? quotient - 1 : quotient
    }
}
