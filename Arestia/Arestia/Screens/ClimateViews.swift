import SwiftUI
import UIKit

// The flat's climate and doors (flatd contract v1.9), in the app's plain native view; the 3D page shows the same
// devices on the model. On Home: Climate, a card with the flat's one temperature (its places behind it, the Climate
// screen) and the radiator thermostat with its target; Doors, a card with each door open or closed. Nothing is shown as
// done before flatd confirmed it, offline devices say so calmly (muted, never the issue colour), and a battery shows
// only when it is low. Charts, the heat map, presence and alerts come later and get their own places.

// MARK: - Home: Climate

/// A temperature: the number in JetBrains Mono, the unit smaller in the text face beside it (a space inside the mono
/// face would be a whole digit wide); "–" when unknown. VoiceOver reads "20.4 °C".
struct Degrees: View {
    let celsius: Double?
    let size: CGFloat
    var color: Color = Ink.primary

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: size * 0.08) {
            Text(verbatim: celsius.map { ClimateWords.number($0) } ?? "–")
                .font(AppFont.number(size, weight: .semibold))
                .contentTransition(.numericText())
            if celsius != nil {
                Text(verbatim: "°C").font(AppFont.text(max(13, size * 0.55), weight: .semibold))
            }
        }
        .foregroundStyle(color)
        // A number never breaks inside itself; the big figures are big already, so they stop growing a little earlier.
        .fixedSize()
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: celsius.map { ClimateWords.temperature($0) } ?? "–"))
    }
}

/// Home's Climate card: the flat's temperature (a tap opens its places), then each radiator thermostat.
struct ClimateCard: View {
    let store: FlatStore

    var body: some View {
        VStack(spacing: 0) {
            if !store.climateSensors.isEmpty {
                FlatTemperatureLink(store: store)
            }
            ForEach(Array(store.thermostats.enumerated()), id: \.element.id) { index, thermostat in
                if index > 0 || !store.climateSensors.isEmpty { SettingsDivider() }
                ThermostatRow(store: store, thermostat: thermostat)
                    .id(index == 0 ? "radiator" : thermostat.id)
            }
        }
        .glassCard()
    }
}

/// The flat's one temperature, big, with how it is made ("Mean of 3 places · 1 offline") and any sensor whose battery
/// is low; the whole row opens the Climate screen.
private struct FlatTemperatureLink: View {
    let store: FlatStore

    var body: some View {
        let temperature = store.flatTemperature
        let offline = store.climateSensors.filter { !$0.state.isReportedOnline }.count
        let low = store.climateSensors.filter { $0.state.hasLowBattery }.map(\.label)
        NavigationLink(value: HomePage.climate) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Degrees(celsius: temperature?.celsius, size: 34)
                    Text(verbatim: ClimateWords.flatSummary(temperature, offline: offline))
                        .font(AppFont.text(13)).foregroundStyle(Ink.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    if let battery = ClimateWords.lowBatteryNames(low) {
                        WarningLine(text: battery, symbol: "battery.25percent").padding(.top, 4)
                    }
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Ink.muted).accessibilityHidden(true)
            }
            .padding(.horizontal, 16).padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressedScale())
        .accessibilityElement(children: .combine)
        // The label names the row; the value carries what it shows (the reading, offline places, a low battery).
        .accessibilityLabel(Text("Flat temperature"))
        .accessibilityValue(Text(verbatim: ClimateWords.flatTemperatureValue(temperature, offline: offline,
                                                                             lowBattery: low)))
        .accessibilityHint(Text("Shows each place"))
        .accessibilityIdentifier("arestia.climate.flat")
    }
}

/// A radiator thermostat: its name and what it does now (heating with the valve's opening, or the target on its way),
/// the target big on the right, − and + for one step (`target_step_c`) around the target slider, and the
/// temperature it measures at the radiator. − and + send once the taps stop, the slider when it is let go; the target
/// shows in the ember while it is on its way (sending, then flatd waiting for the thermostat), never as done before
/// the thermostat reported it, and offline only as flatd last confirmed it. A target flatd gave up on is said in the
/// issue colour until the next change. 4 °C, its frost protection, reads Off.
struct ThermostatRow: View {
    let store: FlatStore
    let thermostat: Device
    @Environment(RenameEditor.self) private var editor
    @Environment(\.dynamicTypeSize) private var typeSize
    /// The target queued by the step buttons, or chosen when the slider is released.
    @State private var draft: Double?
    @State private var sliderStart: Double?
    @State private var sliderPosition: Double?
    @State private var sendLater: Task<Void, Never>?

    private var state: DeviceState { thermostat.state }
    private var online: Bool { state.isReportedOnline }
    private var sliderDraft: Double? {
        guard let sliderStart, let sliderPosition else { return nil }
        return ThermostatSlider(state).targetAfterDrag(from: sliderStart, to: sliderPosition)
    }
    private var sending: Double? { sliderDraft ?? draft ?? store.sendingTarget[thermostat.id] }
    private var shown: Double? {
        ThermostatTarget.shown(draft: sliderDraft ?? draft, sending: store.sendingTarget[thermostat.id], state: state)
    }
    private var onItsWay: Bool { online && (sending != nil || state.pendingTargetC != nil) }
    /// A target flatd gave up on, while nothing newer is being chosen or sent.
    private var notTaken: TargetNotTaken? { sending == nil ? store.targetNotTaken[thermostat.id] : nil }

    var body: some View {
        let editing = editor.isEditing(thermostat.id)
        VStack(alignment: .leading, spacing: 0) {
            // At the largest text sizes the target goes under the words, so neither the name nor the number breaks.
            Group {
                if typeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 8) {
                        words
                        if !editing { targetFigure(alignment: .leading) }
                    }
                } else {
                    HStack(alignment: .top, spacing: 14) {
                        words
                        Spacer(minLength: 8)
                        if !editing { targetFigure(alignment: .trailing) }
                    }
                }
            }
            .renamable(thermostat, store: store)
            if let notTaken {
                WarningLine(text: ClimateWords.targetNotTaken(notTaken)).padding(.top, 10)
            }
            if !editing {
                controls.padding(.top, 12)
                    .disabled(!online || shown == nil)
            }
            if let radiator = state.radiatorC, online {
                Label {
                    Text(verbatim: ClimateWords.atRadiator(radiator))
                } icon: {
                    Image(systemName: "thermometer.medium").font(.system(size: 12, weight: .medium))
                }
                .font(AppFont.text(13)).foregroundStyle(Ink.muted)
                .padding(.top, 10)
            }
            if let battery = ClimateWords.lowBattery(state) {
                WarningLine(text: battery, symbol: "battery.25percent").padding(.top, 8)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .opacity(online ? 1 : 0.6)
        .accessibilityElement(children: .contain)
        // Gone offline: a target chosen and not sent yet is dropped with the controls, never sent unseen.
        .onChange(of: online) { _, isOnline in
            if !isOnline { drop() }
        }
        // Leaving Home sends what − and + chose; a slider still under the finger was not let go, so it sends nothing.
        .onDisappear {
            if sliderStart != nil { drop() } else { sendNow() }
        }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 3) {
            DeviceName(store: store, device: thermostat)
            TimelineView(.periodic(from: .now, by: 60)) { context in
                Text(verbatim: ClimateWords.thermostatStatus(state, sending: sending, now: context.date))
                    .font(AppFont.text(13))
                    .foregroundStyle(ClimateWords.thermostatIsActive(state, sending: sending)
                                     ? AppAccent.arestia.color : Ink.muted)
                    .contentTransition(.opacity)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// The target big, in the ember while it is on its way; Off at frost protection. VoiceOver reads it on the slider.
    private func targetFigure(alignment: HorizontalAlignment) -> some View {
        let color = onItsWay ? AppAccent.arestia.color : Ink.primary
        return VStack(alignment: alignment, spacing: 1) {
            if let shown, ThermostatTarget.isOff(shown) {
                Text("Off").font(AppFont.text(24, weight: .semibold)).foregroundStyle(color)
            } else {
                Degrees(celsius: shown, size: 24, color: color)
            }
            Text("Target").font(AppFont.text(11, weight: .semibold)).tracking(1.1).textCase(.uppercase)
                .foregroundStyle(Ink.muted)
        }
        .accessibilityHidden(true)
    }

    private var controls: some View {
        let slider = ThermostatSlider(state)
        return HStack(spacing: 10) {
            RoundStepButton(symbol: "minus", label: String(localized: "Lower the target")) { step(up: false) }
                .disabled(shown.flatMap { slider.next(from: $0, up: false) } == nil)
            Slider(value: Binding(get: { shown.map { slider.position(for: $0) } ?? slider.positions.lowerBound },
                                  set: { if online, sliderStart != nil { sliderPosition = $0 } }),
                   in: slider.positions, step: slider.positionStep, onEditingChanged: { editing in
                if editing {
                    guard sliderStart == nil else { return }
                    sliderStart = shown.map { slider.position(for: $0) }
                    sendLater?.cancel()
                } else {
                    let chosen = sliderDraft
                    sliderStart = nil
                    sliderPosition = nil
                    if let chosen {
                        draft = chosen
                        sendNow()
                    } else if draft != nil {
                        scheduleDraft()
                    }
                }
            })
            .tint(AppAccent.arestia.color)
            .frame(minHeight: 44)
            .accessibilityLabel(Text("Target"))
            .accessibilityValue(Text(verbatim: shown.map { ClimateWords.target($0) } ?? ""))
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: step(up: true)
                case .decrement: step(up: false)
                @unknown default: break
                }
            }
            RoundStepButton(symbol: "plus", label: String(localized: "Raise the target")) { step(up: true) }
                .disabled(shown.flatMap { slider.next(from: $0, up: true) } == nil)
        }
    }

    /// One step from what is shown; sent once the taps have stopped for a moment.
    private func step(up: Bool) {
        guard online, let from = shown, let next = ThermostatSlider(state).next(from: from, up: up) else { return }
        draft = next
        scheduleDraft()
    }

    private func scheduleDraft() {
        sendLater?.cancel()
        sendLater = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled, sliderStart == nil else { return }
            sendNow()
        }
    }

    /// The draft goes to flatd, unless it is what flatd is already making the target. Compared with the thermostat as
    /// the store has it now: this row may be the one from before the taps' wait, and someone else may have set the
    /// target meanwhile.
    private func sendNow() {
        sendLater?.cancel()
        sendLater = nil
        guard let value = draft else { return }
        draft = nil
        let now = store.device(thermostat.id)?.state ?? state
        guard now.isReportedOnline,
              ThermostatTarget.needsSending(value, sending: store.sendingTarget[thermostat.id], state: now) else { return }
        store.setTarget(thermostat.id, celsius: value)
    }

    /// The draft goes without being sent.
    private func drop() {
        sendLater?.cancel()
        sendLater = nil
        sliderStart = nil
        sliderPosition = nil
        draft = nil
    }
}

// MARK: - Home: Doors

/// Home's Doors card: each door or window contact, closed, tilted or open.
struct DoorsCard: View {
    let store: FlatStore

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(store.contacts.enumerated()), id: \.element.id) { index, contact in
                if index > 0 { SettingsDivider() }
                DoorRow(store: store, contact: contact)
            }
        }
        .glassCard()
    }
}

/// A door: its symbol, its name, and Closed / Tilted / Open on the right (open in the ember, like anything that is on;
/// under the name at the largest text sizes, so the name keeps the width). Offline (or without flatd's `online`) it says
/// with a muted sensor symbol and when it was last seen.
private struct DoorRow: View {
    let store: FlatStore
    let contact: Device
    @Environment(RenameEditor.self) private var editor
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let state = contact.state
        let online = state.isReportedOnline
        let open = online && state.isOpen == true
        HStack(alignment: typeSize.isAccessibilitySize ? .top : .center, spacing: 12) {
            Image(systemName: doorSymbol(online: online, open: open))
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(online ? (open ? AppAccent.arestia.color : Ink.secondary) : Ink.muted)
                .frame(width: 24).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                DeviceName(store: store, device: contact)
                if typeSize.isAccessibilitySize { leaf(state, open: open) }
                if !online {
                    Text(verbatim: state.sensorLastSeen.map { FlatWords.lastSeen($0, now: .now) }
                         ?? String(localized: "Never seen"))
                        .font(AppFont.text(13)).foregroundStyle(Ink.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let battery = ClimateWords.lowBattery(state) {
                    WarningLine(text: battery, symbol: "battery.25percent").padding(.top, 2)
                }
            }
            Spacer(minLength: 8)
            if !typeSize.isAccessibilitySize { leaf(state, open: open) }
        }
        .padding(.horizontal, 16).padding(.vertical, 12).frame(minHeight: 56)
        .renamable(contact, store: store)
        .opacity(online ? 1 : 0.6)
        .accessibilityElement(children: .combine)
    }

    private func doorSymbol(online: Bool, open: Bool) -> String {
        if online { return open ? "door.left.hand.open" : "door.left.hand.closed" }
        let sensor = "sensor.tag.radiowaves.forward"
        return UIImage(systemName: sensor) == nil ? "questionmark.circle" : sensor
    }

    @ViewBuilder private func leaf(_ state: DeviceState, open: Bool) -> some View {
        if !editor.isEditing(contact.id) {
            Text(verbatim: ClimateWords.leaf(state))
                .font(AppFont.text(15, weight: .semibold))
                .foregroundStyle(open ? AppAccent.arestia.color : Ink.muted)
                .contentTransition(.opacity)
        }
    }
}

// MARK: - the Climate screen

/// The flat's temperature and its places, pushed from Home: how fresh it is (as Home says it), the one number big, then
/// each sensor with its temperature, humidity and when it was last seen (offline calmly, the last values muted), the
/// mobile one with the room it is in and where to put it. A battery shows only when it is low. While the app is not
/// live with flatd the readings are the last known ones: quieter, and dimmed as Home is while flatd can't be reached.
struct ClimateScreen: View {
    let store: FlatStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let temperature = store.flatTemperature
        let live = store.link == .live
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ArestiaHeader(title: String(localized: "Climate"), back: { dismiss() }) { EmptyView() }
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 0) {
                        LinkHeading(store: store)
                        LastSeenLine(store: store)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("arestia.climate.connection-status")
                    .padding(.top, 14)
                    VStack(alignment: .leading, spacing: 0) {
                        VStack(alignment: .leading, spacing: 4) {
                            SectionHeading(text: String(localized: "Flat"))
                            Degrees(celsius: temperature?.celsius, size: 44, color: live ? Ink.primary : Ink.secondary)
                            Text(verbatim: ClimateWords.flatRule(temperature))
                                .font(AppFont.text(14)).foregroundStyle(Ink.secondary)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("arestia.climate.summary")
                        .padding(.top, 24)
                        placeList(live: live)
                    }
                    .opacity(store.link == .offline ? 0.72 : 1)
                }
                .padding(.horizontal, 18)
            }
            .padding(.bottom, 40)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.immediately)
        .background { ProvinceWall(accent: .arestia) }
        .toolbar(.hidden, for: .navigationBar)
        .backSwipe()
        .animation(reduceMotion ? nil : .smooth(duration: 0.35), value: store.link)
    }

    @ViewBuilder private func placeList(live: Bool) -> some View {
        let rooms = ClimateRoom.grouped(store.climateSensors)
        SectionTitle(text: String(localized: "Places")).padding(.top, 30).padding(.bottom, 10)
        if rooms.isEmpty {
            Text("No sensors yet").font(AppFont.text(15)).foregroundStyle(Ink.secondary)
                .frame(maxWidth: .infinity).padding(.vertical, 30).glassCard()
        } else {
            VStack(alignment: .leading, spacing: 16) {
                ForEach(rooms) { room in
                    VStack(alignment: .leading, spacing: 6) {
                        SectionHeading(text: ClimateWords.placeGroup(room.id))
                            .accessibilityIdentifier(room.id.map { "arestia.climate.room.\($0)" }
                                                     ?? "arestia.climate.not-placed")
                            .padding(.horizontal, 4)
                        VStack(spacing: 0) {
                            ForEach(Array(room.sensors.enumerated()), id: \.element.id) { index, sensor in
                                if index > 0 { SettingsDivider() }
                                PlaceRow(store: store, sensor: sensor, live: live)
                            }
                        }
                        .glassCard()
                    }
                }
            }
        }
    }
}

/// One place: the sensor's name and its line (where a movable one is, last seen, offline), the temperature big on the
/// right with the humidity under it; a movable sensor's room as a menu under it.
private struct PlaceRow: View {
    let store: FlatStore
    let sensor: Device
    /// The app follows flatd live; else the readings are the last known ones and quieter.
    let live: Bool
    @Environment(RenameEditor.self) private var editor
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let state = sensor.state
        VStack(alignment: .leading, spacing: 0) {
            Group {
                if typeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 6) {
                        words
                        reading
                    }
                } else {
                    HStack(alignment: .top, spacing: 12) {
                        words
                        Spacer(minLength: 8)
                        if !editor.isEditing(sensor.id) { reading }
                    }
                }
            }
            .renamable(sensor, store: store)
            if let battery = ClimateWords.lowBattery(state) {
                WarningLine(text: battery, symbol: "battery.25percent").padding(.top, 8)
            }
            if state.isMovable, !state.roomChoices.isEmpty, !editor.isEditing(sensor.id) {
                RoomMenu(store: store, sensor: sensor).padding(.top, 12)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 3) {
            DeviceName(store: store, device: sensor)
            TimelineView(.periodic(from: .now, by: 60)) { context in
                Text(verbatim: ClimateWords.placeLine(sensor, now: context.date))
                    .font(AppFont.text(13)).foregroundStyle(Ink.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// The last values of an offline sensor stay, muted: flatd keeps them, and they are what was last known. While the
    /// app is not live, every reading is quieter.
    private var reading: some View {
        let state = sensor.state
        let color = !state.isReportedOnline ? Ink.muted : live ? Ink.primary : Ink.secondary
        return VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 2) {
            Degrees(celsius: state.temperatureC, size: 20, color: color)
            if let humidity = state.humidityPercent {
                HStack(spacing: 4) {
                    Image(systemName: "humidity").font(.system(size: 11, weight: .medium))
                    Text(verbatim: FlatWords.percent(humidity)).font(AppFont.text(13))
                }
                .foregroundStyle(Ink.muted)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: ClimateWords.humidity(humidity)))
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Where the mobile sensor is: a quiet well with the room (or Not placed) and a menu of the rooms flatd offers; while
/// flatd records it, "Moving to Kitchen…" with a spinner.
private struct RoomMenu: View {
    let store: FlatStore
    let sensor: Device

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Ink.rowRadius, style: .continuous)
        let asked = store.placing[sensor.id]
        Menu {
            Picker(selection: Binding(get: { sensor.placedRoom ?? "" },
                                      set: { store.place(sensor.id, inRoom: $0.isEmpty ? nil : $0) })) {
                ForEach(sensor.state.roomChoices, id: \.self) { room in
                    Text(verbatim: ClimateWords.roomName(room)).tag(room)
                }
                Text("Not placed").tag("")
            } label: {
                Text("Room")
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "mappin.and.ellipse").font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Ink.secondary).frame(width: 20).accessibilityHidden(true)
                Text("Room").font(AppFont.text(14, weight: .medium)).foregroundStyle(Ink.primary)
                Spacer(minLength: 8)
                if let asked {
                    ProgressView().controlSize(.small).tint(Ink.secondary)
                    Text(verbatim: ClimateWords.placing(asked)).font(AppFont.text(13))
                        .foregroundStyle(AppAccent.arestia.color)
                } else {
                    Text(verbatim: sensor.placedRoom.map { ClimateWords.roomName($0) } ?? String(localized: "Not placed"))
                        .font(AppFont.text(13)).foregroundStyle(Ink.secondary)
                }
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Ink.muted).accessibilityHidden(true)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .frame(minHeight: 44)
            .background(shape.fill(Ink.field))
            .overlay(shape.strokeBorder(Ink.edge, lineWidth: 1))
            .contentShape(shape)
        }
        .disabled(asked != nil)
        .accessibilityLabel(Text("Room"))
        .accessibilityValue(Text(verbatim: sensor.placedRoom.map { ClimateWords.roomName($0) }
                                 ?? String(localized: "Not placed")))
    }
}
