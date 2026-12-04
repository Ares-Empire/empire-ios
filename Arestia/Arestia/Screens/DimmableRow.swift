import SwiftUI

struct DimmableRow: View {
    let store: FlatStore
    let device: Device
    @Environment(RenameEditor.self) private var editor
    @State private var dragging: Int?

    private var motion: MotionLight? { store.motionLight(forLight: device.id) }
    private var on: Bool { device.state.on == true }
    private var busy: Bool { store.isWorkingOnLight(device.id) }
    private var brightness: Int { (on ? device.state.brightness : nil) ?? motion?.manualBrightness ?? 1 }

    var body: some View {
        let editing = editor.isEditing(device.id)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    DeviceName(store: store, device: device)
                    TimelineView(.periodic(from: .now, by: 60)) { context in
                        Text(verbatim: MotionWords.lightStatus(device.state, motion: motion, now: context.date))
                            .font(AppFont.text(13))
                            .foregroundStyle(on ? AppAccent.arestia.color : Ink.muted)
                    }
                }
                Spacer()
                if !editing {
                    PowerButton(isOn: on, busy: busy, label: device.label) { store.setLight(device.id, on: !on) }
                        .disabled(!device.state.online)
                }
            }
            .renamable(device, store: store)
            if on, !editing {
                HStack {
                    stepButton(-1)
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
                    stepButton(1)
                }
                .disabled(busy || !device.state.online)
            }
            if let motion, !editing {
                NavigationLink(value: motion.id) {
                    HStack {
                        Text("Motion")
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(Ink.muted)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .onChange(of: on) { _, isOn in
            if !isOn { dragging = nil }
        }
        .opacity(device.state.online ? 1 : 0.6)
        .accessibilityElement(children: .contain)
    }

    private func stepButton(_ step: Int) -> some View {
        let next = brightness + step
        return Button {
            store.setBrightness(device.id, next)
        } label: {
            Image(systemName: step < 0 ? "minus" : "plus")
                .frame(minWidth: 44, minHeight: 44)
        }
        .buttonStyle(.borderless)
        .disabled(!(1...100).contains(next))
        .accessibilityLabel(step < 0 ? Text("Decrease brightness") : Text("Increase brightness"))
    }
}

struct BrightnessSlider: View {
    @Binding var brightness: Int
    var onEditingChanged: (Bool) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                Text("Brightness")
                Spacer()
                Text(verbatim: FlatWords.percent(brightness))
                    .monospacedDigit()
            }
            Slider(value: Binding(get: { MotionWords.position(for: brightness) },
                                  set: { brightness = MotionWords.brightness(at: $0) }),
                   onEditingChanged: onEditingChanged)
                .accessibilityLabel(Text("Brightness"))
                .accessibilityValue(Text(verbatim: FlatWords.percent(brightness)))
                .accessibilityAdjustableAction { direction in
                    let step = direction == .increment ? 1 : -1
                    brightness = min(100, max(1, brightness + step))
                }
        }
        .frame(minHeight: 44)
        .tint(AppAccent.arestia.color)
    }
}
