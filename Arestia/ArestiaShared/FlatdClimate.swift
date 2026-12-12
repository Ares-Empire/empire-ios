import Foundation

// flatd's climate devices: temperature and humidity sensors (`ht`), radiator thermostats (`trv`) and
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
    /// A sensor flatd says is fixed (`movable: false`).
    var isFixed: Bool { if case .bool(false)? = fields["movable"] { true } else { false } }
    /// The v1.14 flat-temperature flag. A missing flag leaves the v1.9 rule in effect.
    var countsForFlat: Bool? {
        if case let .bool(counts)? = fields["counts_for_flat"] { counts } else { nil }
    }

    /// Online for the climate kinds (`ht`, `trv`, `contact`): only when flatd says `online: true`. Their state always
    /// carries the field (contract v1.9), so one without it is not shown as live or counted (unlike the switches'
    /// `online`, which takes a missing field as online).
    var isReportedOnline: Bool { if case .bool(true)? = fields["online"] { true } else { false } }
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
    var sliderMinC: Double? { climateNumber("slider_min_c") }
    var sliderMaxC: Double? { climateNumber("slider_max_c") }
    /// The v1.14 controls offer Off and this configured range above it.
    var sliderRange: ClosedRange<Double>? {
        guard let low = sliderMinC, let high = sliderMaxC,
              ThermostatTarget.off < low, low < high, high <= 30 else { return nil }
        return low...high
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

/// The flat's one temperature, the mean of its reporting sensors under the v1.14 rule.
nonisolated struct FlatTemperature: Equatable, Sendable {
    let celsius: Double
    /// How many sensors the mean is of.
    let places: Int
    /// A room name is available only if all contributing readings come from the same known room.
    let room: String?

    init?(_ devices: [Device]) {
        let readings = devices.compactMap { device -> (celsius: Double, room: String?)? in
            let state = device.state
            let counts = state.fields["counts_for_flat"] == nil ? state.isFixed : state.countsForFlat == true
            guard device.isClimateSensor, state.isReportedOnline, counts,
                  let celsius = state.temperatureC else { return nil }
            return (celsius, device.placedRoom)
        }
        guard let first = readings.first else { return nil }
        // Sum the wire readings in tenths so binary addition cannot move a tie across the rounding boundary.
        let tenths = readings.reduce(0.0) { $0 + ($1.celsius * 10).rounded() }
        let rounded = (tenths / Double(readings.count)).rounded(.toNearestOrAwayFromZero)
        celsius = rounded == 0 ? 0 : rounded / 10
        places = readings.count
        room = readings.allSatisfy { $0.room == first.room } ? first.room : nil
    }
}

/// The Climate screen's places, in room order and then in flatd's device order within each room.
nonisolated struct ClimateRoom: Identifiable {
    let id: String?
    let sensors: [Device]

    static func grouped(_ sensors: [Device]) -> [Self] {
        let choices = sensors.lazy.map(\.state.roomChoices).first { !$0.isEmpty } ?? []
        let byRoom = Dictionary(grouping: sensors, by: \.placedRoom)
        var seen = Set<String>()
        let rooms = (choices + sensors.compactMap(\.placedRoom)).filter { seen.insert($0).inserted }
        var groups = rooms.compactMap { room in byRoom[room].map { Self(id: room, sensors: $0) } }
        if let unplaced = byRoom[nil] {
            groups.append(Self(id: nil, sensors: unplaced))
        }
        return groups
    }
}

/// The slider's positions and the − / + controls share the same selectable targets.
nonisolated struct ThermostatSlider {
    private let configured: ClosedRange<Double>?
    private let accepted: ClosedRange<Double>
    private let step: Double

    init(_ state: DeviceState) {
        configured = state.sliderRange
        accepted = state.targetRange
        step = state.targetStep
    }

    var positions: ClosedRange<Double> {
        guard let configured else { return accepted }
        return 0...(1 + ((configured.upperBound - configured.lowerBound) / step).rounded())
    }

    var positionStep: Double { configured == nil ? step : 1 }

    func position(for target: Double) -> Double {
        guard let configured else { return min(accepted.upperBound, max(accepted.lowerBound, target)) }
        if ThermostatTarget.isOff(target) { return 0 }
        let clamped = min(configured.upperBound, max(configured.lowerBound, target))
        return 1 + ((clamped - configured.lowerBound) / step).rounded()
    }

    func target(at position: Double) -> Double {
        guard let configured else { return position }
        if position < 1 { return ThermostatTarget.off }
        return ((configured.lowerBound + (position - 1) * step) * 10).rounded() / 10
    }

    /// Only a release at a different stop selects a target. The original stop can represent a target set elsewhere.
    func targetAfterDrag(from start: Double, to end: Double) -> Double? {
        let origin = positions.lowerBound
        let first = ((start - origin) / positionStep).rounded()
        let last = ((end - origin) / positionStep).rounded()
        return first == last ? nil : target(at: origin + last * positionStep)
    }

    func next(from target: Double, up: Bool) -> Double? {
        let next: Double
        if let configured, up && target < configured.lowerBound {
            next = configured.lowerBound
        } else if let configured, !up && target <= configured.lowerBound {
            next = ThermostatTarget.off
        } else {
            next = ThermostatTarget.stepped(target, up: up, step: step, range: configured ?? accepted)
        }
        return (up ? next > target : next < target) && !ThermostatTarget.same(next, target) ? next : nil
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

    /// Two targets are the same to the tenth flatd works in.
    static func same(_ one: Double, _ other: Double) -> Bool { abs(one - other) < 0.05 }

    /// The target a thermostat's row shows. Online: the one chosen on the phone and not sent yet (`draft`), else the
    /// one being sent (`sending`), else flatd's pending one, else the confirmed one. Offline: only the target flatd
    /// confirmed (`target_c`, or nothing), never a draft or a request on its way, which would read as confirmed there.
    static func shown(draft: Double?, sending: Double?, state: DeviceState) -> Double? {
        guard state.isReportedOnline else { return state.targetC }
        return draft ?? sending ?? state.pendingTargetC ?? state.targetC
    }

    /// Whether a target chosen on the phone still has to go to flatd: not when flatd is already making it the target
    /// (the request being sent, else flatd's pending target, else the confirmed one). `state` is the thermostat's state
    /// at the moment of sending, not as it was when − or + was tapped: someone else may have set it meanwhile.
    static func needsSending(_ celsius: Double, sending: Double?, state: DeviceState) -> Bool {
        guard let asked = sending ?? state.pendingTargetC ?? state.targetC else { return true }
        return !same(asked, celsius)
    }
}

/// A target flatd gave up on (contract v1.9, "Thermostat body"): when nothing confirms a target, flatd sets
/// `pending_target_c` back to `null` and `target_c` stays what the thermostat reports. The command had answered 200, so
/// only the state says it; the row says it until the next change of the thermostat's target. Only for the newest target
/// this phone asked for: flatd also clears a pending target without knowing whether the thermostat took it (when a
/// replacement can't reach the gateway), and a target someone else set is theirs to follow.
nonisolated struct TargetNotTaken: Equatable, Sendable {
    /// The target flatd gave up on.
    let asked: Double
    /// The target the thermostat kept (nil when unknown).
    let still: Double?

    init(asked: Double, still: Double?) {
        self.asked = asked
        self.still = still
    }

    /// The give-up in one change of the state (`patch` laid over `before` makes `after`): the target this phone asked
    /// for last (`asked`) was pending, is gone, and `target_c` didn't reach it. Nil for a confirmation, any other
    /// change, a pending target this phone didn't ask for last, and a change older by flatd's `updated_at` than the
    /// state shown (a status read that crossed the command's answer on the way, not news).
    init?(asked: Double?, before: DeviceState, patch: DeviceState, after: DeviceState) {
        guard let asked, let pending = before.pendingTargetC, ThermostatTarget.same(pending, asked),
              after.pendingTargetC == nil else { return nil }
        if let sent = patch.updatedAt, let shown = before.updatedAt, sent < shown { return nil }
        if let target = after.targetC, ThermostatTarget.same(target, asked) { return nil }
        self.init(asked: asked, still: after.targetC)
    }

    /// Whether it is still so in `state`: nothing new on its way, and the thermostat's target what it was.
    func holds(in state: DeviceState) -> Bool {
        guard state.pendingTargetC == nil else { return false }
        switch (still, state.targetC) {
        case (nil, nil): return true
        case let (kept?, now?): return ThermostatTarget.same(kept, now)
        default: return false
        }
    }

    /// Whether flatd may still confirm or give up on `asked`, the target this phone asked for last, after a change
    /// that was not its give-up: not once the thermostat reports it, nor once flatd waits for another target instead
    /// (flatd confirms only the newest). A state with neither (no target pending, another target) keeps it: the
    /// phone's request may still be on its way, or the change was an older status read.
    static func stillAwaited(_ asked: Double, in state: DeviceState) -> Bool {
        if let pending = state.pendingTargetC { return ThermostatTarget.same(pending, asked) }
        if let target = state.targetC, ThermostatTarget.same(target, asked) { return false }
        return true
    }
}

private extension Int {
    /// Division rounding towards minus infinity (Swift's `/` rounds towards zero).
    nonisolated func floorDivided(by divisor: Int) -> Int {
        let quotient = self / divisor
        return (self % divisor != 0 && (self < 0) != (divisor < 0)) ? quotient - 1 : quotient
    }
}
