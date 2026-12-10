import SwiftUI

/// A dimmable light under Lighting (flatd 1.8): the same line as a switch's (its name, the status in the ember while on,
/// the power button); while on, the brightness slider with − and +, sent when the finger lets go. A light a motion light
/// switches has a Motion link at the bottom of its row: what the motion light does now, and its screen behind it.
struct DimmableRow: View {
    let store: FlatStore
    let device: Device
    @Environment(RenameEditor.self) private var editor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dragging: Int?

    private var motion: MotionLight? { store.motionLight(forLight: device.id) }
    private var on: Bool { device.state.on == true }
    private var busy: Bool { store.isWorkingOnLight(device.id) }
    private var brightness: Int { (on ? device.state.brightness : nil) ?? motion?.manualBrightness ?? 1 }

    var body: some View {
        let editing = editor.isEditing(device.id)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    DeviceName(store: store, device: device)
                    TimelineView(.periodic(from: .now, by: 60)) { context in
                        Text(verbatim: MotionWords.lightStatus(device.state, motion: motion, now: context.date))
                            .font(AppFont.text(13))
                            .foregroundStyle(on ? AppAccent.arestia.color : Ink.muted)
                            .contentTransition(.opacity)
                    }
                }
                Spacer(minLength: 8)
                if !editing {
                    PowerButton(isOn: on, busy: busy, label: device.label) { store.setLight(device.id, on: !on) }
                        .disabled(!device.state.online)
                }
            }
            .renamable(device, store: store)
            if on, !editing {
                BrightnessSlider(brightness: Binding(get: { dragging ?? brightness }, set: { value in
                    if dragging != nil { dragging = value }
                    else if value != brightness { store.setBrightness(device.id, value) }
                }), onEditingChanged: { editing in
                    if editing {
                        dragging = brightness
                    } else {
                        let selected = dragging
                        dragging = nil
                        if let selected, selected != brightness { store.setBrightness(device.id, selected) }
                    }
                })
                .disabled(busy || !device.state.online)
                .padding(.top, 12)
                .transition(.opacity)
            }
            if let motion, !editing {
                MotionLink(motion: motion).padding(.top, 12)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: on)
        .onChange(of: on) { _, isOn in
            if !isOn { dragging = nil }
        }
        .opacity(device.state.online ? 1 : 0.6)
        .accessibilityElement(children: .contain)
    }
}

/// The way to a light's Motion screen, inside its row: a quiet well with what the motion light does now ("Night until
/// 06:00", "Off") and the chevron, as the blinds' outlined buttons are quiet.
private struct MotionLink: View {
    let motion: MotionLight
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Ink.rowRadius, style: .continuous)
        NavigationLink(value: HomePage.motion(motion.id)) {
            HStack(spacing: 10) {
                Image(systemName: "figure.walk.motion").font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Ink.secondary).frame(width: 20).accessibilityHidden(true)
                // At the largest text sizes the value goes under the word, so neither breaks inside a word.
                if typeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 2) {
                        title
                        value
                    }
                    Spacer(minLength: 8)
                } else {
                    title
                    Spacer(minLength: 8)
                    value.multilineTextAlignment(.trailing)
                }
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Ink.muted).accessibilityHidden(true)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .frame(minHeight: 44)
            .background(shape.fill(Ink.field))
            .overlay(shape.strokeBorder(Ink.edge, lineWidth: 1))
            .contentShape(shape)
        }
        .buttonStyle(PressedScale())
        .accessibilityElement(children: .combine)
    }

    private var title: some View {
        Text("Motion").font(AppFont.text(14, weight: .medium)).foregroundStyle(Ink.primary)
    }

    @ViewBuilder private var value: some View {
        if let value = MotionWords.linkValue(motion) {
            Text(verbatim: value).font(AppFont.text(13))
                .foregroundStyle(motion.error == nil ? Ink.secondary : StatusTone.issueColor)
        }
    }
}

/// A light's brightness: − and + as round buttons for one percent, the slider in the ember between them, and the
/// percent in JetBrains Mono. The slider's lower third covers 1–10 %, where night levels sit (`MotionWords.position`).
/// The same on Home (sending) and in the phase sheet (a draft). The percent goes above the slider at the largest text
/// sizes, so the slider keeps its width.
struct BrightnessSlider: View {
    @Binding var brightness: Int
    var onEditingChanged: (Bool) -> Void = { _ in }
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .trailing, spacing: 6) {
                percent
                controls
            }
        } else {
            HStack(spacing: 10) {
                controls
                percent
            }
        }
    }

    private var controls: some View {
        HStack(spacing: 10) {
            RoundStepButton(symbol: "minus", label: String(localized: "Decrease brightness")) { step(-1) }
                .disabled(brightness <= 1)
            Slider(value: Binding(get: { MotionWords.position(for: brightness) },
                                  set: { brightness = MotionWords.brightness(at: $0) }),
                   onEditingChanged: onEditingChanged)
                .tint(AppAccent.arestia.color)
                // The track is thin; the slider keeps a 44 pt tall area to grab.
                .frame(minHeight: 44)
                .accessibilityLabel(Text("Brightness"))
                .accessibilityValue(Text(verbatim: FlatWords.percent(brightness)))
                .accessibilityAdjustableAction { direction in step(direction == .increment ? 1 : -1) }
            RoundStepButton(symbol: "plus", label: String(localized: "Increase brightness")) { step(1) }
                .disabled(brightness >= 100)
        }
    }

    /// The percent, as wide as "100 %" so the slider keeps still while the number changes.
    private var percent: some View {
        ZStack(alignment: .trailing) {
            Text(verbatim: FlatWords.percent(100)).hidden()
            Text(verbatim: FlatWords.percent(brightness))
        }
        .font(AppFont.number(15, weight: .semibold)).foregroundStyle(Ink.primary)
        .accessibilityHidden(true)
    }

    private func step(_ change: Int) {
        brightness = min(100, max(1, brightness + change))
    }
}
