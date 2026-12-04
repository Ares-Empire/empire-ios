import SwiftUI

struct MotionScreen: View {
    let store: FlatStore
    let id: String
    @State private var selectedPlan: String?
    @State private var editor: PhaseEditor?
    @State private var conversion: MotionWords.Conversion?
    @State private var conversionRevision: Int?
    @State private var confirmingMode = false
    @State private var messages: [String] = []
    #if DEBUG
    @State private var openedPhase = false
    #endif

    var body: some View {
        Group {
            if let light = store.motionLight(id) {
                Form {
                    Section {
                        Toggle("Motion turns the light on", isOn: Binding(get: { light.enabled }, set: { enabled in
                            Task {
                                let result = await store.setMotionEnabled(id, enabled)
                                show(result, schedule: light.schedule)
                            }
                        }))
                        .toggleStyle(EmpireSwitchStyle(accent: .arestia))
                        .disabled(store.isWorkingOnMotion(id))
                    }
                    Section("Now") {
                        Text(verbatim: MotionWords.nowLine(light))
                        Text(verbatim: MotionWords.holder(light)).foregroundStyle(Ink.secondary)
                    }
                    scheduleSections(light)
                    SensorSection(sensor: light.sensor.flatMap { store.device($0) })
                }
                #if DEBUG
                .task {
                    guard !openedPhase, let argument = LaunchArguments.value("-openPhase") else { return }
                    openedPhase = true
                    let parts = argument.split(separator: ":", maxSplits: 1)
                    guard parts.count == 2, let index = Int(parts[1]) else { return }
                    let plan = String(parts[0])
                    guard light.schedule.phase(plan: plan, index: index) != nil else { return }
                    selectedPlan = plan
                    edit(light, plan: plan, index: index)
                }
                #endif
            } else {
                Text("Motion light unavailable")
            }
        }
        .navigationTitle("Motion")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editor) { editor in
            PhaseSheet(store: store, id: id, editor: editor)
        }
        .confirmationDialog("Change schedule mode?", isPresented: $confirmingMode, titleVisibility: .visible) {
            Button("Save") { saveConversion() }
            Button("Cancel", role: .cancel) { conversion = nil }
        } message: {
            if let conversion { Text(verbatim: MotionWords.conversionMessage(conversion)) }
        }
        .onChange(of: confirmingMode) { _, presented in
            if !presented { conversion = nil }
        }
    }

    @ViewBuilder private func scheduleSections(_ light: MotionLight) -> some View {
        let schedule = conversion?.schedule ?? light.schedule
        let editable = light.schedule.isEditable && light.revision != nil
        let keys = schedule.isEditable ? (schedule.mode?.planKeys ?? []) : schedule.plans.keys.sorted()
        let plan = selectedPlan.flatMap { keys.contains($0) ? $0 : nil } ?? keys.first

        Section {
            if let error = light.error { Text(verbatim: error).foregroundStyle(StatusTone.issueColor) }
            ForEach(Array(messages.enumerated()), id: \.offset) { _, message in
                Text(verbatim: message).foregroundStyle(StatusTone.issueColor)
            }
            if editable, let mode = schedule.mode {
                Picker("Schedule", selection: Binding(get: { mode }, set: { next in
                    guard next != mode, let converted = MotionWords.convert(light.schedule, to: next) else { return }
                    conversion = converted
                    conversionRevision = light.revision
                    confirmingMode = true
                })) {
                    ForEach(MotionLight.Schedule.Mode.allCases, id: \.self) { mode in
                        Text(verbatim: MotionWords.modeName(mode)).tag(mode)
                    }
                }
                .disabled(store.isWorkingOnMotion(id))
            } else {
                Text("Read-only schedule")
                if let mode = schedule.mode {
                    Text(verbatim: MotionWords.modeName(mode)).foregroundStyle(Ink.secondary)
                } else if let mode = schedule.modeID {
                    Text(verbatim: mode).foregroundStyle(Ink.secondary)
                }
            }
            if keys.count > 1, let plan {
                Picker("Day", selection: Binding(get: { plan }, set: { selectedPlan = $0 })) {
                    ForEach(keys, id: \.self) { key in
                        Text(verbatim: MotionWords.planName(key, abbreviated: true)).tag(key)
                    }
                }
                .pickerStyle(.segmented)
            }
        }
        if let plan {
            let phases = schedule.plans[plan] ?? []
            Section {
                PhaseBar(phases: phases)
                ForEach(Array(phases.enumerated()), id: \.offset) { index, phase in
                    if editable {
                        Button { edit(light, plan: plan, index: index) } label: {
                            phaseRow(phase, editable: true)
                        }
                    } else {
                        phaseRow(phase, editable: false)
                    }
                }
                if editable {
                    Button("Add phase") { edit(light, plan: plan, index: nil) }
                }
            }
            .disabled(store.isWorkingOnMotion(id) || confirmingMode)
        }
    }

    private func phaseRow(_ phase: MotionLight.Phase, editable: Bool) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text(verbatim: phase.name).foregroundStyle(Ink.primary)
                Text(verbatim: MotionWords.period(phase)).foregroundStyle(Ink.secondary)
            }
            Spacer()
            if editable { Image(systemName: "chevron.right").foregroundStyle(Ink.muted) }
        }
        .frame(minHeight: 44)
    }

    private func edit(_ light: MotionLight, plan: String, index: Int?) {
        guard light.schedule.isEditable, let revision = light.revision else { return }
        editor = PhaseEditor(light: light, plan: plan, index: index, revision: revision)
    }

    private func saveConversion() {
        guard let conversion, let revision = conversionRevision else { return }
        self.conversion = nil
        Task {
            let result = await store.saveSchedule(id, conversion.schedule, revision: revision)
            show(result, schedule: conversion.schedule)
        }
    }

    private func show(_ result: FlatStore.ScheduleSave, schedule: MotionLight.Schedule) {
        switch result {
        case .saved, .failed: messages = []
        case let .problems(problems): messages = problems.map { MotionWords.problem($0, in: schedule) }
        case .changedElsewhere: messages = [String(localized: "Changed elsewhere")]
        }
    }
}

private struct PhaseBar: View {
    let phases: [MotionLight.Phase]

    var body: some View {
        let segments = MotionWords.segments(phases)
        VStack(alignment: .leading) {
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(Ink.field)
                    ForEach(segments) { segment in
                        Rectangle()
                            .fill(AppAccent.arestia.color)
                            .frame(width: geometry.size.width * Double(segment.end - segment.start) / 1440)
                            .offset(x: geometry.size.width * Double(segment.start) / 1440)
                    }
                }
            }
            .frame(height: 8)
            HStack {
                Text(verbatim: "00:00")
                Spacer()
                Text(verbatim: "24:00")
            }
            ForEach(segments) { segment in
                if let end = segment.endLabel {
                    Text(verbatim: MotionWords.overnightEnd(phases[segment.id], end: end))
                }
            }
        }
        .font(.caption)
        .foregroundStyle(Ink.secondary)
        .accessibilityElement(children: .combine)
    }
}

private struct SensorSection: View {
    let sensor: Device?

    var body: some View {
        Section("Sensor") {
            if let sensor { Text(verbatim: sensor.label) }
            if let status = MotionWords.sensorStatus(sensor?.state) {
                Text(verbatim: status)
            } else if let state = sensor?.state {
                LabeledContent("Battery") {
                    Text(verbatim: MotionWords.batteryReading(state.battery))
                }
                if state.hasLowBattery {
                    Label("Sensor battery is low", systemImage: "battery.25percent")
                        .foregroundStyle(StatusTone.issueColor)
                }
                LabeledContent("Light level") {
                    Text(verbatim: MotionWords.sensorLightName(state.sensorLightLevel))
                }
                if let lastSeen = state.sensorLastSeen {
                    Text(verbatim: FlatWords.lastSeen(lastSeen, now: .now))
                } else {
                    LabeledContent("Last seen") { Text("Unknown") }
                }
                LabeledContent("Signal") {
                    Text(verbatim: MotionWords.signalReading(state.rssi))
                }
            }
        }
    }
}
