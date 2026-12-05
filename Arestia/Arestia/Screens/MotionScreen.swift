import SwiftUI

/// A motion light's page (flatd 1.8), pushed from its light's Motion link on Home: the app's own header with the back
/// arrow (the system's back swipe stays), then glass cards under small-capitals headings: the switch for the whole
/// motion light; Now, the phase in big type with its times, brightness and stay-on, and who holds the light; Schedule,
/// the mode as a menu, the day for the other two modes, the 24-hour bar, the phases and Add phase; Sensor, its readings,
/// with the low battery and being offline in the issue colour. Changing the mode asks first (an alert, its Save in ink).
struct MotionScreen: View {
    private static let end = "motion-end"
    let store: FlatStore
    let id: String
    @State private var selectedPlan: String?
    @State private var editor: PhaseEditor?
    @State private var conversion: MotionWords.Conversion?
    @State private var conversionRevision: Int?
    @State private var confirmingMode = false
    @State private var messages: [String] = []
    /// The switch's new position while flatd confirms it, shown with a spinner beside it (the switch would otherwise
    /// jump back under the finger until the answer comes).
    @State private var askedEnabled: Bool?
    @Environment(\.dismiss) private var dismiss
    #if DEBUG
    @State private var launched = false
    #endif

    var body: some View {
        let light = store.motionLight(id)
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ArestiaHeader(title: String(localized: "Motion"), subtitle: light?.label, back: { dismiss() }) {
                        EmptyView()
                    }
                    Group {
                        if let light {
                            content(light)
                        } else {
                            Text("Motion light unavailable").font(AppFont.text(15)).foregroundStyle(Ink.secondary)
                                .frame(maxWidth: .infinity).multilineTextAlignment(.center).padding(.top, 120)
                        }
                    }
                    .padding(.horizontal, 18)
                }
                .padding(.bottom, 40)
                Color.clear.frame(height: 1).id(Self.end)
            }
            #if DEBUG
            .task(id: light != nil) {
                // Screenshots: `-scrollToEnd` shows the sensor card.
                guard light != nil, LaunchArguments.current.contains("-scrollToEnd") else { return }
                try? await Task.sleep(for: .milliseconds(400))
                proxy.scrollTo(Self.end, anchor: .bottom)
            }
            #endif
        }
        .scrollIndicators(.hidden)
        .background { ProvinceWall(accent: .arestia) }
        .toolbar(.hidden, for: .navigationBar)
        .backSwipe()
        .sheet(item: $editor) { editor in
            PhaseSheet(store: store, id: id, editor: editor)
        }
        .alert(Text("Change schedule mode?"), isPresented: $confirmingMode, presenting: conversion) { converted in
            Button(role: .cancel) { conversion = nil } label: { Text("Cancel") }
            // A plain button in the screen's ink, not Apple's filled default (CLAUDE.md → The look).
            Button { save(converted) } label: { Text("Save") }
        } message: { converted in
            Text(verbatim: MotionWords.conversionMessage(converted))
        }
        .onChange(of: confirmingMode) { _, presented in
            if !presented { conversion = nil }
        }
        #if DEBUG
        .task(id: light != nil) { launch(light) }
        #endif
    }

    @ViewBuilder private func content(_ light: MotionLight) -> some View {
        enabledCard(light).padding(.top, 14)
        SectionTitle(text: String(localized: "Now")).padding(.top, 30).padding(.bottom, 10)
        NowCard(light: light)
        SectionTitle(text: String(localized: "Schedule")).padding(.top, 30).padding(.bottom, 10)
        let warnings = (light.error.map { [$0] } ?? []) + messages
        if !warnings.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(warnings.enumerated()), id: \.offset) { _, warning in WarningLine(text: warning) }
            }
            .padding(.horizontal, 4).padding(.bottom, 12)
        }
        scheduleCard(light)
        SectionTitle(text: String(localized: "Sensor")).padding(.top, 30).padding(.bottom, 10)
        SensorCard(sensor: light.sensor.flatMap { store.device($0) })
    }

    // MARK: the switch

    private func enabledCard(_ light: MotionLight) -> some View {
        Toggle(isOn: Binding(get: { askedEnabled ?? light.enabled }, set: { enabled in
            askedEnabled = enabled
            Task {
                let result = await store.setMotionEnabled(id, enabled)
                askedEnabled = nil
                show(result, schedule: light.schedule)
            }
        })) {
            HStack(spacing: 10) {
                Text("Motion turns the light on").font(AppFont.text(15, weight: .medium)).foregroundStyle(Ink.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if askedEnabled != nil { ProgressView().tint(Ink.secondary) }
            }
        }
        .toggleStyle(EmpireSwitchStyle(accent: .arestia))
        .disabled(store.isWorkingOnMotion(id))
        .padding(.horizontal, 16).padding(.vertical, 10)
        .frame(minHeight: 58)
        .glassCard()
    }

    // MARK: the schedule

    /// The schedule under one clock tick a minute: the day shown (unless one was picked) and the mark of now come from
    /// the same moment, so at 00:00 both move to the new day without word from flatd.
    private func scheduleCard(_ light: MotionLight) -> some View {
        TimelineView(.everyMinute) { context in
            scheduleCard(light, now: context.date)
        }
    }

    @ViewBuilder private func scheduleCard(_ light: MotionLight, now: Date) -> some View {
        let schedule = conversion?.schedule ?? light.schedule
        let editable = light.schedule.isEditable && light.revision != nil
        let keys = schedule.isEditable ? (schedule.mode?.planKeys ?? []) : schedule.plans.keys.sorted()
        let plan = MotionWords.shownPlan(chosen: selectedPlan, keys: keys, mode: schedule.mode, now: now)
        let busy = store.isWorkingOnMotion(id) || confirmingMode

        VStack(spacing: 0) {
            if editable, let mode = schedule.mode {
                modeMenu(light, shown: mode)
            } else {
                readOnlyRow(schedule)
            }
            if let plan {
                let phases = schedule.plans[plan] ?? []
                SettingsDivider()
                VStack(spacing: 16) {
                    if keys.count > 1 {
                        dayPicker(keys, chosen: plan)
                    }
                    // A morning part opens its phase in the plan of the day before.
                    PhaseBar(schedule: schedule, plan: plan,
                             nowMinute: MotionWords.nowMinute(on: plan, mode: schedule.mode, now: now),
                             open: editable ? { segment in
                                 edit(light, plan: segment.plan, index: segment.phase)
                             } : nil)
                        .disabled(busy)
                }
                .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 16)
                ForEach(Array(phases.enumerated()), id: \.offset) { index, phase in
                    SettingsDivider()
                    PhaseRow(phase: phase, open: editable ? { edit(light, plan: plan, index: index) } : nil)
                        .disabled(busy)
                }
                if editable {
                    SettingsDivider()
                    Button { edit(light, plan: plan, index: nil) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "plus").font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(AppAccent.arestia.color).frame(width: 22)
                            Text("Add phase").font(AppFont.text(15, weight: .medium)).foregroundStyle(Ink.primary)
                            Spacer(minLength: 8)
                        }
                        .padding(.horizontal, 16).frame(minHeight: 52).contentShape(Rectangle())
                    }
                    .buttonStyle(SettingsRowStyle())
                    .disabled(busy)
                }
            }
        }
        .glassCard()
    }

    /// The mode as a menu row: three long names would not fit side by side.
    private func modeMenu(_ light: MotionLight, shown mode: MotionLight.Schedule.Mode) -> some View {
        Menu {
            Picker(selection: Binding(get: { mode }, set: { ask(light, shown: mode, next: $0) })) {
                ForEach(MotionLight.Schedule.Mode.allCases, id: \.self) { mode in
                    Text(verbatim: MotionWords.modeName(mode)).tag(mode)
                }
            } label: {
                Text("Schedule")
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "calendar").font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Ink.secondary).frame(width: 22)
                Text(verbatim: MotionWords.modeName(mode)).font(AppFont.text(15, weight: .medium))
                    .foregroundStyle(Ink.primary).multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Ink.muted)
            }
            .padding(.horizontal, 16).padding(.vertical, 8).frame(minHeight: 52).contentShape(Rectangle())
        }
        .disabled(store.isWorkingOnMotion(id))
        .accessibilityLabel(Text("Schedule"))
        .accessibilityValue(Text(verbatim: MotionWords.modeName(mode)))
    }

    /// A schedule this version can't edit: shown as it is, never sent back.
    private func readOnlyRow(_ schedule: MotionLight.Schedule) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "lock").font(.system(size: 15, weight: .medium))
                .foregroundStyle(Ink.secondary).frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text("Read-only schedule").font(AppFont.text(15, weight: .medium)).foregroundStyle(Ink.primary)
                if let mode = schedule.mode {
                    Text(verbatim: MotionWords.modeName(mode)).font(AppFont.text(12)).foregroundStyle(Ink.muted)
                } else if let mode = schedule.modeID {
                    Text(verbatim: mode).font(AppFont.number(12, weight: .regular)).foregroundStyle(Ink.muted)
                }
            }
            Spacer(minLength: 8)
        }
        .padding(.horizontal, 16).padding(.vertical, 8).frame(minHeight: 58)
        .accessibilityElement(children: .combine)
    }

    /// Weekdays | Weekend, or Mon … Sun. Fixed-size day tiles: their labels may shrink at the largest text sizes.
    private func dayPicker(_ keys: [String], chosen: String) -> some View {
        ChoiceSegments(items: keys, chosen: chosen, accessibilityName: { MotionWords.planName($0) },
                       choose: { selectedPlan = $0 }) { key, isChosen in
            Text(verbatim: MotionWords.planName(key, abbreviated: true))
                .font(AppFont.text(13, weight: isChosen ? .semibold : .medium))
                .lineLimit(1).minimumScaleFactor(0.5)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Day"))
    }

    // MARK: actions

    private func edit(_ light: MotionLight, plan: String, index: Int?) {
        guard light.schedule.isEditable, let revision = light.revision else { return }
        editor = PhaseEditor(light: light, plan: plan, index: index, revision: revision)
    }

    /// A new mode: the converted schedule is shown behind the question; nothing is saved before Save.
    private func ask(_ light: MotionLight, shown mode: MotionLight.Schedule.Mode,
                     next: MotionLight.Schedule.Mode) {
        guard next != mode, let converted = MotionWords.convert(light.schedule, to: next) else { return }
        conversion = converted
        conversionRevision = light.revision
        confirmingMode = true
    }

    private func save(_ converted: MotionWords.Conversion) {
        guard let revision = conversionRevision else { return }
        conversion = nil
        Task {
            let result = await store.saveSchedule(id, converted.schedule, revision: revision)
            show(result, schedule: converted.schedule)
        }
    }

    private func show(_ result: FlatStore.ScheduleSave, schedule: MotionLight.Schedule) {
        switch result {
        case .saved, .failed: messages = []
        case let .problems(problems): messages = problems.map { MotionWords.problem($0, in: schedule) }
        case .changedElsewhere: messages = [String(localized: "Changed elsewhere")]
        }
    }

    #if DEBUG
    /// Screenshots: `-openPhase <plan>:<index>` opens a phase's sheet, `-changeMode <mode>` asks to change the mode
    /// (`every_day`, `weekdays_weekend`, `each_day`), `-showPlan <plan>` shows that plan's day (`-scrollToEnd`: above).
    private func launch(_ light: MotionLight?) {
        guard let light, !launched else { return }
        launched = true
        if let plan = LaunchArguments.value("-showPlan") { selectedPlan = plan }
        if let raw = LaunchArguments.value("-changeMode"), let next = MotionLight.Schedule.Mode(rawValue: raw),
           let mode = light.schedule.mode {
            ask(light, shown: mode, next: next)
        }
        guard let argument = LaunchArguments.value("-openPhase") else { return }
        let parts = argument.split(separator: ":", maxSplits: 1)
        guard parts.count == 2, let index = Int(parts[1]) else { return }
        let plan = String(parts[0])
        guard light.schedule.phase(plan: plan, index: index) != nil else { return }
        selectedPlan = plan
        edit(light, plan: plan, index: index)
    }
    #endif
}

// MARK: - Now

/// What the motion light does now: the phase's name big, its times, brightness and stay-on quietly under it (or until
/// when motion does nothing), and who holds the light.
private struct NowCard: View {
    let light: MotionLight

    var body: some View {
        let phase = light.activePhase
        let quiet = phase == nil || !light.enabled || phase?.motion == false
        let held = light.heldBy == .motion || light.heldBy == .manual
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: MotionWords.nowTitle(light))
                .font(AppFont.text(phase == nil ? 21 : 26, weight: .bold))
                .foregroundStyle(quiet ? Ink.secondary : Ink.primary)
                .fixedSize(horizontal: false, vertical: true)
            if let phase {
                PhaseFacts(phase: phase).padding(.top, 8)
            } else if let wait = MotionWords.nowWait(light) {
                Text(verbatim: wait).font(AppFont.text(14)).foregroundStyle(Ink.secondary)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 6)
            }
            Rectangle().fill(Ink.line).frame(height: 1).padding(.vertical, 14)
            Label {
                Text(verbatim: MotionWords.holder(light)).fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: Self.symbol(light.heldBy)).font(.system(size: 14, weight: .medium))
            }
            .font(AppFont.text(14, weight: .medium))
            .foregroundStyle(held ? AppAccent.arestia.color : Ink.muted)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(accent: held ? .arestia : nil, raised: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: MotionWords.nowLine(light) + ". " + MotionWords.holder(light)))
    }

    private static func symbol(_ holder: MotionLight.HeldBy?) -> String {
        switch holder {
        case .motion: "figure.walk.motion"
        case .manual: "hand.tap"
        case .unknown: "questionmark.circle"
        case nil: "lightbulb.slash"
        }
    }
}

/// A phase's details in quiet type: its times, brightness, stay-on and whether only in the dark; or that motion does
/// nothing in it. One line, or one under the other where they don't fit.
private struct PhaseFacts: View {
    let phase: MotionLight.Phase

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) { facts }
            VStack(alignment: .leading, spacing: 4) { facts }
        }
        .foregroundStyle(Ink.secondary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: MotionWords.phaseSummary(phase)))
    }

    @ViewBuilder private var facts: some View {
        Fact(symbol: "clock", text: MotionWords.period(phase), mono: true)
        if phase.motion {
            Fact(symbol: "sun.max", text: FlatWords.percent(phase.brightness), mono: true)
            Fact(symbol: "timer", text: MotionWords.stayOnName(phase.stayOn), mono: true)
            if phase.onlyWhenDark { Fact(symbol: "moon", text: nil) }
        } else {
            Fact(symbol: "moon.zzz", text: String(localized: "Motion off"))
        }
    }
}

private struct Fact: View {
    let symbol: String
    let text: String?
    var mono = false

    var body: some View {
        let font = mono ? AppFont.number(12.5, weight: .medium) : AppFont.text(13, weight: .medium)
        HStack(spacing: 5) {
            // The symbol grows with its words.
            Image(systemName: symbol).font(font).imageScale(.small).foregroundStyle(Ink.muted)
            if let text {
                Text(verbatim: text).font(font).fixedSize()
            }
        }
    }
}

// MARK: - the schedule's pieces

/// One phase in the schedule card: a mark in its colour on the bar, its name and details; opens its sheet.
private struct PhaseRow: View {
    let phase: MotionLight.Phase
    let open: (() -> Void)?

    var body: some View {
        if let open {
            Button(action: open) { label(chevron: true) }
                .buttonStyle(SettingsRowStyle())
                .accessibilityHint(Text("Edit phase"))
        } else {
            label(chevron: false)
        }
    }

    private func label(chevron: Bool) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: phase.name).font(AppFont.text(15, weight: .medium)).foregroundStyle(Ink.primary)
                    .multilineTextAlignment(.leading)
                PhaseFacts(phase: phase)
            }
            .padding(.leading, 14)
            .overlay(alignment: .leading) {
                Capsule().fill(phase.motion ? AppAccent.arestia.color : Ink.muted.opacity(0.6)).frame(width: 4)
            }
            Spacer(minLength: 8)
            if chevron {
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Ink.muted)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 11)
        .frame(minHeight: 58)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: MotionWords.phaseSummary(phase)))
    }
}

/// The 24-hour bar of one plan: hour marks at 0, 6, 12, 18 and 24; each phase a segment in the ember (one in which
/// motion does nothing in a quiet grey), its name inside where it fits; a phase crossing midnight runs to 24. The
/// morning before the first phase belongs to the night before (`MotionWords.segments`): the previous day's crossing
/// phases start the bar in a quieter, dashed tone (every day: the plan's own; each day: the day before's). Where the
/// night's morning is not on this bar (weekdays & weekend, each day), "→ 06:00" under the bar's end says where it ends.
/// The mark of now sits on today's bar (`nowMinute`). Tapping a segment opens its phase, a morning part the one in the
/// day before's plan; each tap area stays clear of its neighbours (`PhaseBarLayout`). VoiceOver reads the bar as one
/// summary; the phase rows below open the phases.
private struct PhaseBar: View {
    let schedule: MotionLight.Schedule
    let plan: String
    /// The minute of now when this bar is today's, else nil.
    let nowMinute: Int?
    let open: ((MotionWords.Segment) -> Void)?

    private static let height: CGFloat = 44

    var body: some View {
        let segments = MotionWords.segments(schedule, plan: plan)
        let inset = PhaseBarLayout.inset
        VStack(spacing: 6) {
            GeometryReader { box in
                let width = box.size.width
                let spans = segments.map { PhaseBarLayout.visible(start: $0.start, end: $0.end, width: width) }
                let hits = PhaseBarLayout.hitSpans(spans, width: width)
                let track = RoundedRectangle(cornerRadius: 11, style: .continuous)
                ZStack(alignment: .topLeading) {
                    track.fill(Ink.field)
                    track.strokeBorder(Ink.edge, lineWidth: 1)
                    ForEach([6, 12, 18], id: \.self) { hour in
                        Rectangle().fill(Ink.line).frame(width: 1, height: Self.height - 2 * inset)
                            .offset(x: width * CGFloat(hour) / 24 - 0.5, y: inset)
                    }
                    ForEach(Array(segments.enumerated()), id: \.element.id) { index, segment in
                        piece(segment, visible: spans[index], hit: hits[index])
                    }
                    if let nowMinute {
                        NowMark(height: Self.height)
                            .offset(x: width * CGFloat(nowMinute) / 1440 - NowMark.width / 2, y: -NowMark.overhang)
                            .allowsHitTesting(false)
                    }
                }
            }
            .frame(height: Self.height)
            HourMarks()
            if let segment = segments.first(where: { $0.endsNextDay != nil }), let end = segment.endsNextDay {
                Text(verbatim: "→ " + end).font(AppFont.number(10.5, weight: .semibold))
                    .foregroundStyle(tone(segment))
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.top, -3)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("24 hours"))
        .accessibilityValue(Text(verbatim: MotionWords.barSummary(segments, in: schedule, nowMinute: nowMinute)))
    }

    private func phase(_ segment: MotionWords.Segment) -> MotionLight.Phase? {
        schedule.phase(plan: segment.plan, index: segment.phase)
    }

    private func tone(_ segment: MotionWords.Segment) -> Color {
        phase(segment)?.motion == false ? Ink.secondary : AppAccent.arestia.color
    }

    /// One segment: drawn in its span, answering taps in its hit span (which holds the drawn one).
    private func piece(_ segment: MotionWords.Segment, visible: PhaseBarLayout.Span,
                       hit: PhaseBarLayout.Span) -> some View {
        let name = phase(segment)?.name ?? ""
        let tone = tone(segment)
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        // The phase itself solid in its tone; its morning part a faint tint with a dashed edge.
        let solid = !segment.carriesOver && phase(segment)?.motion == true
        let fill = solid ? tone : tone.opacity(segment.carriesOver ? 0.12 : 0.16)
        let ink = solid ? AppAccent.onColor : tone
        let stroke = segment.carriesOver ? StrokeStyle(lineWidth: 1, dash: [3, 2.5]) : StrokeStyle(lineWidth: 1)
        return Button { open?(segment) } label: {
            shape.fill(Ink.background)
                .overlay(shape.fill(fill))
                .overlay(shape.strokeBorder(solid ? .clear : tone.opacity(0.55), style: stroke))
                .overlay {
                    // The name only where it fits whole.
                    ViewThatFits(in: .horizontal) {
                        Text(verbatim: name).font(AppFont.text(11.5, weight: .semibold)).lineLimit(1)
                            .foregroundStyle(ink)
                            .padding(.horizontal, 3)
                        Color.clear.frame(width: 0, height: 0)
                    }
                    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                }
                .frame(width: visible.width, height: Self.height - 2 * PhaseBarLayout.inset)
                .offset(x: visible.lower - hit.lower)
                .frame(width: hit.width, height: Self.height, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressedScale())
        .disabled(open == nil)
        .offset(x: hit.lower)
    }
}

/// Now on today's bar: a thin line in ink across it, with a dot on top. No shadow: it moves.
private struct NowMark: View {
    let height: CGFloat
    static let width: CGFloat = 8
    static let overhang: CGFloat = 4

    var body: some View {
        ZStack(alignment: .top) {
            Capsule().fill(Ink.primary).frame(width: 2, height: height + 2 * Self.overhang)
            Circle().fill(Ink.primary).frame(width: Self.width, height: Self.width)
        }
        .frame(width: Self.width)
    }
}

/// 0, 6, 12, 18, 24 under the bar: the ends flush with its edges, the others centred on their hour.
private struct HourMarks: View {
    private let font = AppFont.number(10.5, weight: .medium)

    var body: some View {
        // The row's height follows the text size; the marks sit in it.
        Text(verbatim: "0").font(font).hidden()
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay {
                GeometryReader { box in
                    ForEach([0, 6, 12, 18, 24], id: \.self) { hour in
                        let x = hour == 0 ? 40 : hour == 24 ? box.size.width - 40 : box.size.width * CGFloat(hour) / 24
                        Text(verbatim: "\(hour)").font(font).foregroundStyle(Ink.muted).fixedSize()
                            .frame(width: 80, alignment: hour == 0 ? .leading : hour == 24 ? .trailing : .center)
                            .position(x: x, y: box.size.height / 2)
                    }
                }
            }
    }
}

// MARK: - Sensor

/// The motion sensor's readings: battery, light level, last seen and signal. Below 20 % battery a line in the issue
/// colour says so. Offline, that comes first, and only the last seen time and the last battery reading follow, marked
/// as last known: flatd keeps an offline sensor's last values, and an empty battery is the likeliest reason.
private struct SensorCard: View {
    let sensor: Device?

    var body: some View {
        let state = sensor?.state
        let offline = MotionWords.sensorStatus(state)
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: offline == nil ? "sensor" : "wifi.slash").font(.system(size: 15, weight: .medium))
                    .foregroundStyle(offline == nil ? Ink.secondary : StatusTone.issueColor).frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: sensor?.label ?? String(localized: "Sensor"))
                        .font(AppFont.text(15, weight: .medium)).foregroundStyle(Ink.primary)
                    if let offline {
                        Text(verbatim: offline).font(AppFont.text(13.5, weight: .semibold))
                            .foregroundStyle(StatusTone.issueColor)
                    }
                }
                Spacer(minLength: 8)
            }
            .padding(.horizontal, 16).padding(.vertical, 10).frame(minHeight: 56)
            .accessibilityElement(children: .combine)
            if let state {
                SettingsDivider()
                SensorRow(symbol: Self.battery(state.battery), title: String(localized: "Battery"),
                          value: MotionWords.batteryReading(state.battery), mono: state.battery != nil,
                          note: offline == nil ? nil : String(localized: "Last known"),
                          warning: state.hasLowBattery ? String(localized: "Sensor battery is low") : nil)
                if offline == nil {
                    SettingsDivider()
                    SensorRow(symbol: Self.light(state.sensorLightLevel), title: String(localized: "Light level"),
                              value: MotionWords.sensorLightName(state.sensorLightLevel))
                }
                SettingsDivider()
                SensorRow(symbol: "clock", title: String(localized: "Last seen"),
                          value: state.sensorLastSeen.map { FlatWords.moment($0, now: .now) }
                              ?? String(localized: "Unknown"),
                          mono: state.sensorLastSeen != nil)
                if offline == nil {
                    SettingsDivider()
                    SensorRow(symbol: "antenna.radiowaves.left.and.right", title: String(localized: "Signal"),
                              value: MotionWords.signalReading(state.rssi), mono: state.rssi != nil)
                }
            }
        }
        .glassCard()
    }

    private static func battery(_ level: Double?) -> String {
        guard let level else { return "battery.0percent" }
        switch level {
        case 75...: return "battery.100percent"
        case 50..<75: return "battery.75percent"
        case 20..<50: return "battery.50percent"
        case 5..<20: return "battery.25percent"
        default: return "battery.0percent"
        }
    }

    private static func light(_ level: SensorLightLevel?) -> String {
        switch level {
        case .dark: "moon"
        case .twilight: "sun.horizon"
        case .bright: "sun.max"
        case nil: "circle.dashed"
        }
    }
}

/// One reading: a symbol, what it is (with a quiet note, or a warning, under it) and its value. At the largest text
/// sizes the value goes under the title.
private struct SensorRow: View {
    let symbol: String
    let title: String
    let value: String
    var mono = false
    var note: String? = nil
    var warning: String? = nil
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 15, weight: .medium))
                .foregroundStyle(warning == nil ? Ink.secondary : StatusTone.issueColor).frame(width: 22)
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 2) {
                    words
                    reading
                }
                Spacer(minLength: 0)
            } else {
                words
                Spacer(minLength: 8)
                reading
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10).frame(minHeight: 50)
        .accessibilityElement(children: .combine)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: title).font(AppFont.text(15, weight: .medium)).foregroundStyle(Ink.primary)
            if let note {
                Text(verbatim: note).font(AppFont.text(12)).foregroundStyle(Ink.muted)
            }
            if let warning {
                Text(verbatim: warning).font(AppFont.text(13, weight: .semibold)).foregroundStyle(StatusTone.issueColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var reading: some View {
        Text(verbatim: value)
            .font(mono ? AppFont.number(13.5, weight: .medium) : AppFont.text(14))
            .foregroundStyle(warning == nil ? Ink.secondary : StatusTone.issueColor)
            .multilineTextAlignment(.trailing)
    }
}
