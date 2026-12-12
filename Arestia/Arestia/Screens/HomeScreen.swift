import SwiftUI

/// What Home pushes: a motion light's page, or the flat's climate.
enum HomePage: Hashable {
    case motion(String)
    case climate
}

struct HomeScreen: View {
    let store: FlatStore
    var visible = true
    @Environment(PresenceController.self) private var presence
    @Environment(\.scenePhase) private var scenePhase
    /// Lifts the presence dot to the middle of its first line at every text size.
    @ScaledMetric(relativeTo: .body) private var dotLift: CGFloat = 5
    let openSettings: () -> Void
    let reconnect: () -> Void
    @State private var editor = RenameEditor()
    @State private var path: [HomePage] = []
    #if DEBUG
    @State private var openedMotion = false
    #endif
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        NavigationStack(path: $path) {
            home
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(for: HomePage.self) { page in
                    switch page {
                    case let .motion(id): MotionScreen(store: store, id: id)
                    // Its places can be renamed as on Home: the same editor.
                    case .climate: ClimateScreen(store: store).environment(editor)
                    }
                }
        }
        .task(id: visible && path.isEmpty && scenePhase == .active) {
            guard visible, path.isEmpty, scenePhase == .active else { return }
            presence.refresh()
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
                presence.refresh()
            }
        }
        .undoBar(Binding(get: { store.offer }, set: { store.offer = $0 }), accent: .arestia)
        .alert(Text(verbatim: AlarmWords.armAnywayTitle()), isPresented: askingToArm,
               presenting: store.armConfirmation) { confirmation in
            Button(role: .cancel) { store.armConfirmation = nil } label: { Text("Cancel") }
            // A plain button in the screen's ink, not Apple's filled default (CLAUDE.md → The look).
            Button { store.armAnyway(confirmation) } label: { Text("Arm anyway") }
        } message: { confirmation in
            Text(verbatim: AlarmWords.armAnywayMessage(confirmation, names: { store.device($0)?.label },
                                                       reasons: unwatchedReason))
        }
    }

    private var askingToArm: Binding<Bool> {
        Binding(get: { store.armConfirmation != nil }, set: { if !$0 { store.armConfirmation = nil } })
    }

    /// Why a door isn't watched, from its state as the app has it, when flatd's answer did not say.
    private func unwatchedReason(_ id: String) -> String? {
        guard let state = store.device(id)?.state else { return nil }
        if !state.online { return "offline" }
        return state.isOpen == true ? "open" : nil
    }

    private var home: some View {
        ScrollViewReader { proxy in
            WordmarkScrollView(word: "ARESTIA") {
                VStack(alignment: .leading, spacing: 0) {
                    ArestiaHeader(title: "Arestia") {
                        GlassIconButton(symbol: "gearshape", label: String(localized: "Settings"), action: openSettings)
                    }
                    content(scroll: proxy).padding(.horizontal, 18)
                        .animation(reduceMotion ? nil : .smooth(duration: 0.35), value: store.isCooking)
                        .animation(reduceMotion ? nil : .smooth(duration: 0.35), value: store.link)
                }
            }
            .scrollIndicators(.hidden)
            // Scrolling away from a name being edited saves it (the field saves when the keyboard goes).
            .scrollDismissesKeyboard(.immediately)
            .refreshable { store.retry() }
            #if DEBUG
            .task(id: store.hasSnapshot) {
                // Screenshots: `-scrollToEnd` shows the band; `-scrollTo fans|climate|doors|lights|blinds`; `-openClimate`
                // pushes the Climate screen; `-renameDevice <id>` opens a device's name for editing (`-renameText
                // <text>` types into it).
                guard store.hasSnapshot else { return }
                try? await Task.sleep(for: .milliseconds(400))
                guard !Task.isCancelled else { return }
                if !openedMotion, let id = LaunchArguments.value("-openMotion"), store.motionLight(id) != nil {
                    openedMotion = true
                    path = [.motion(id)]
                }
                if !openedMotion, LaunchArguments.current.contains("-openClimate"), !store.climateSensors.isEmpty {
                    openedMotion = true
                    path = [.climate]
                }
                if LaunchArguments.current.contains("-scrollToEnd") { proxy.scrollToWordmark() }
                if let place = LaunchArguments.value("-scrollTo") { proxy.scrollTo(place, anchor: .top) }
                if let id = LaunchArguments.value("-renameDevice"), let device = store.device(id) {
                    editor.begin(device, in: store)
                    if let typed = LaunchArguments.value("-renameText") { editor.text = DeviceNames.typed(typed) }
                }
            }
            #endif
        }
        .environment(editor)
        .background { ProvinceWall(accent: .arestia) }
    }

    @ViewBuilder private func content(scroll: ScrollViewProxy) -> some View {
        StatusSummary(store: store).padding(.top, 14)
        if !store.hasSnapshot || store.link == .refused { presenceLine }
        switch (store.link, store.hasSnapshot) {
        case (.refused, _):
            CalmCard(symbol: "key", title: String(localized: "The flat service refused the key"),
                     text: String(localized: "flatd has a new key. Pair again with a new code from flatd."),
                     action: (String(localized: "Pair again"), reconnect))
                .padding(.top, 22)
        case (_, false) where store.link == .offline:
            CalmCard(symbol: "moon.zzz", title: FlatdError.unreachable.message(),
                     text: String(localized: "Arestia keeps trying by itself."),
                     action: (String(localized: "Try again"), { store.retry() }))
                .padding(.top, 22)
        case (_, false):
            ProgressView().tint(Ink.secondary).frame(maxWidth: .infinity).padding(.top, 120)
        default:
            flat(scroll: scroll).opacity(store.link == .offline ? 0.72 : 1)
        }
    }

    @ViewBuilder private var presenceLine: some View {
        // The state's colour is the dot only, as Home's Live light; the words stay in secondary ink.
        if let line = presence.line {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Circle().fill(line.tone.color(.arestia)).frame(width: 7, height: 7)
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + dotLift }
                    .accessibilityHidden(true)
                Text(verbatim: line.text())
                    .font(AppFont.text(14))
                    .foregroundStyle(Ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 8)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("arestia.presence")
            .id("presence")
        }
    }

    @ViewBuilder private func flat(scroll: ScrollViewProxy) -> some View {
        let actions = HomeActions(modes: store.modes, scenes: store.scenes)
        let hasSensors = !store.climateSensors.isEmpty
        // The alarm, when flatd has one, first: right under the status line, above the tiles (B423d).
        if let alarm = store.alarm {
            AlarmCard(store: store, alarm: alarm).padding(.top, 18).id("alarm")
        }
        presenceLine
        if hasSensors || !actions.tiles.isEmpty {
            let layout = dynamicTypeSize >= .xxLarge
                ? AnyLayout(VStackLayout(spacing: 10))
                : AnyLayout(HStackLayout(spacing: 10))
            layout {
                if hasSensors {
                    let toRadiator = !store.thermostats.isEmpty
                    TemperatureTile(temperature: store.flatTemperature, showsRadiator: toRadiator) {
                        withAnimation(reduceMotion ? nil : .smooth(duration: 0.35)) {
                            scroll.scrollTo(toRadiator ? "radiator" : "climate-card", anchor: .top)
                        }
                    }
                }
                ForEach(actions.tiles) { entry in
                    HomeActionTile(store: store, entry: entry)
                }
            }
            .padding(.top, store.alarm == nil ? 22 : 12)
        }
        if let cooking = store.cooking, cooking.active {
            CookingCard(store: store, mode: cooking).padding(.top, 16)
                .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
        }
        if !store.fans.isEmpty {
            SectionTitle(text: String(localized: "Fans"), value: FanCard.countLine(store.fans))
                .padding(.top, 30).padding(.bottom, 10).id("fans")
            FanCard(store: store)
        }
        if !store.lights.isEmpty {
            SectionTitle(text: String(localized: "Lighting"), value: FanCard.countLine(store.lights))
                .padding(.top, 30).padding(.bottom, 10).id("lights")
            SwitchCard(store: store, devices: store.lights)
        }
        if !store.rollos.isEmpty {
            SectionTitle(text: String(localized: "Blinds")).padding(.top, 30).padding(.bottom, 10).id("blinds")
            BlindCard(store: store)
        }
        if hasSensors || !store.thermostats.isEmpty {
            SectionTitle(text: String(localized: "Climate")).padding(.top, 30).padding(.bottom, 10).id("climate")
            ClimateCard(store: store).id("climate-card")
        }
        if !store.contacts.isEmpty {
            SectionTitle(text: String(localized: "Doors"), value: ClimateWords.openCount(store.contacts))
                .padding(.top, 30).padding(.bottom, 10).id("doors")
            DoorsCard(store: store)
        }
        if !store.others.isEmpty {
            SectionTitle(text: String(localized: "More")).padding(.top, 30).padding(.bottom, 10)
            SwitchCard(store: store, devices: store.others)
        }
    }
}

/// The state in one line, big, and how fresh it is: "All quiet" · LIVE, or "Cooking", or last seen while not live.
private struct StatusSummary: View {
    let store: FlatStore

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            LinkHeading(store: store)
            // While cooking, the cooking card below says it; the line would only repeat it.
            if store.hasSnapshot, !store.isCooking {
                // While the front door's grace runs or the alarm went off, "All quiet" would be wrong, and so it is
                // when that was the last thing heard before the link dropped: the alarm card right below says what is
                // going on, or that it is unknown without a connection.
                if !store.alarmHidesAllQuiet {
                    Text(verbatim: FlatWords.summary(cooking: store.isCooking, fans: store.fans, rollos: store.rollos))
                        .font(AppFont.text(26, weight: .bold))
                        // Not live: the last known state, quieter, and why it may be old.
                        .foregroundStyle(store.link == .live ? Ink.primary : Ink.secondary)
                        .contentTransition(.opacity)
                        .padding(.top, 6)
                }
                LastSeenLine(store: store)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("arestia.home.connection-status")
    }
}

// MARK: - cooking

/// Cooking while it runs (the owner: "in the app it shows that cooking is active and one click deactivates fans and rolls
/// blind to fav spot"): since when, what its devices do right now, and Done cooking.
private struct CookingCard: View {
    let store: FlatStore
    let mode: FlatMode

    var body: some View {
        let devices = mode.devices.compactMap(store.device)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                ZStack {
                    Circle().fill(AppAccent.arestia.color.opacity(0.16))
                    Image(systemName: "flame.fill").font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(AppAccent.arestia.color)
                }
                .frame(width: 44, height: 44)
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Cooking").font(AppFont.text(19, weight: .bold)).foregroundStyle(Ink.primary)
                    if let since = mode.since {
                        Text(verbatim: FlatWords.since(since)).font(AppFont.number(12.5)).foregroundStyle(Ink.secondary)
                    }
                }
            }
            if !devices.isEmpty {
                Text(verbatim: FlatWords.devicesNow(devices))
                    .font(AppFont.text(13.5)).foregroundStyle(Ink.secondary).lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 14)
            }
            Button {
                #if DEBUG && ARESTIA_GATE
                let timing = GateAction.cooking(mode.id)
                GateAction.$current.withValue(timing) { store.setMode(mode.id, active: false) }
                #else
                store.setMode(mode.id, active: false)
                #endif
            } label: {
                BusyLabel(text: Text("Done cooking"), busy: store.isWorking("mode:" + mode.id))
            }
            .buttonStyle(FormButtonStyle(accent: .arestia, busy: store.isWorking("mode:" + mode.id)))
            .disabled(store.isWorking("mode:" + mode.id))
            .padding(.top, 18)
            Text("Fans off, the blind goes to its favourite spot.")
                .font(AppFont.text(12.5)).foregroundStyle(Ink.muted)
                .frame(maxWidth: .infinity).multilineTextAlignment(.center)
                .padding(.top, 9)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(accent: .arestia, raised: true)
        .accessibilityElement(children: .contain)
    }
}

// MARK: - modes and scenes

private struct HomeActionTile: View {
    let store: FlatStore
    let entry: HomeActions.Entry

    private var busy: Bool { store.isWorking(entry.id) }

    var body: some View {
        Button(action: run) {
            HomeTile(title: entry.title) {
                if busy {
                    ProgressView().tint(Ink.secondary)
                } else {
                    Image(systemName: FlatWords.symbol(mode: entry.actionID))
                        .font(.system(size: 19, weight: .medium))
                        .foregroundStyle(entry.actionID == FlatMode.cookingID ? AppAccent.arestia.color : Ink.primary)
                }
            }
        }
        .buttonStyle(PressedScale())
        .disabled(busy)
        .accessibilityHint(entry.kind == .mode ? Text("Turns it on") : Text("Runs it once"))
    }

    private func run() {
        switch entry.kind {
        case .mode:
            #if DEBUG && ARESTIA_GATE
            let timing = GateAction.cooking(entry.actionID)
            GateAction.$current.withValue(timing) { store.setMode(entry.actionID, active: true) }
            #else
            store.setMode(entry.actionID, active: true)
            #endif
        case .scene:
            store.runScene(entry.actionID, title: entry.title)
        }
    }
}

private struct TemperatureTile: View {
    let temperature: FlatTemperature?
    /// Where a tap goes: the first radiator, else the Climate card (a flat with sensors only).
    let showsRadiator: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HomeTile(title: ClimateWords.temperatureTileTitle(), shortTitle: ClimateWords.temperatureTileShortTitle()) {
                Degrees(celsius: temperature?.celsius, size: 19)
            }
        }
        .buttonStyle(PressedScale())
        .accessibilityLabel(Text(verbatim: ClimateWords.temperatureTileLabel(temperature)))
        .accessibilityHint(showsRadiator ? Text("Shows the radiator") : Text("Shows the Climate section"))
    }
}

private struct HomeTile<Figure: View>: View {
    let title: String
    /// A shorter title for a one-word title too long for the tile: a word can't wrap, so it would break inside itself.
    var shortTitle: String? = nil
    @ViewBuilder let figure: () -> Figure

    var body: some View {
        VStack(spacing: 9) {
            figure().frame(minHeight: 24).accessibilityHidden(true)
            if let shortTitle {
                ViewThatFits(in: .horizontal) {
                    // The whole word only with a little air to the tile's edges, as the wrapping titles have.
                    titleText(title).padding(.horizontal, 6)
                    titleText(shortTitle)
                }
            } else {
                titleText(title)
            }
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 82)
        .glassCard()
        .contentShape(RoundedRectangle(cornerRadius: Ink.cardRadius, style: .continuous))
    }

    private func titleText(_ text: String) -> some View {
        Text(verbatim: text).font(AppFont.text(13, weight: .semibold)).foregroundStyle(Ink.primary)
            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - fans

/// Every fan: on or off with one tap, and how long it runs (15, 30, 60 min, or until off) with the time left.
struct FanCard: View {
    let store: FlatStore

    /// "1 on", "2 on", nil while none runs (the fans, and the lights).
    static func countLine(_ devices: [Device]) -> String? {
        let running = devices.filter { $0.state.on == true }.count
        return running == 0 ? nil : String(localized: "\(running) on")
    }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(store.fans.enumerated()), id: \.element.id) { index, fan in
                if index > 0 { SettingsDivider() }
                FanRow(store: store, fan: fan)
            }
        }
        .glassCard()
    }
}

private struct FanRow: View {
    let store: FlatStore
    let fan: Device
    @Environment(RenameEditor.self) private var editor

    var body: some View {
        let on = fan.state.on == true
        TimelineView(.periodic(from: .now, by: 15)) { context in
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 3) {
                        DeviceName(store: store, device: fan)
                        Text(verbatim: FlatWords.fanStatus(fan.state, now: context.date))
                            .font(AppFont.text(13)).foregroundStyle(on ? AppAccent.arestia.color : Ink.muted)
                            .contentTransition(.opacity)
                    }
                    Spacer(minLength: 8)
                    // While its name is edited the field takes the line (with Cancel where the button was).
                    if !editor.isEditing(fan.id) {
                        PowerButton(isOn: on, busy: store.isWorking("power:" + fan.id),
                                    label: fan.label) {
                            store.setFan(fan.id, on: !on)
                        }
                    }
                }
                TimerSegments(chosen: FlatWords.runningChoice(fan.state, now: context.date)) { timer in
                    store.setFan(fan.id, on: true, minutes: timer.minutes)
                }
                .disabled(store.isWorking("power:" + fan.id) || !fan.state.online)
            }
            .padding(.horizontal, 16).padding(.vertical, 14)
            .opacity(fan.state.online ? 1 : 0.6)
        }
        .renamable(fan, store: store)
        .accessibilityElement(children: .contain)
    }
}

/// Switches besides the fans, on or off: the lights under Lighting, plugs and the rest under More.
private struct SwitchCard: View {
    let store: FlatStore
    let devices: [Device]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(devices.enumerated()), id: \.element.id) { index, device in
                if index > 0 { SettingsDivider() }
                if device.kind == .light, device.isDimmable, !device.hasLevels {
                    DimmableRow(store: store, device: device)
                } else {
                    SwitchRow(store: store, device: device)
                }
            }
        }
        .glassCard()
    }
}

private struct SwitchRow: View {
    let store: FlatStore
    let device: Device
    @Environment(RenameEditor.self) private var editor

    private var on: Bool { device.state.on == true }
    private var isEditing: Bool { editor.isEditing(device.id) }
    private var settingLevel: Bool { store.isWorking("level:" + device.id) }
    private var switchingPower: Bool { store.isWorking("power:" + device.id) }

    var body: some View {
        Group {
            if device.hasLevels, let levels = device.levels {
                VStack(spacing: 8) {
                    switchLine.padding(.top, 14).renamable(device, store: store)
                    if !isEditing {
                        levelPicker(levels).padding(.horizontal, 16)
                    }
                }
                .padding(.bottom, 14)
            } else {
                switchLine.padding(.vertical, 14).renamable(device, store: store)
            }
        }
        .opacity(device.state.online ? 1 : 0.6)
        .accessibilityElement(children: .contain)
    }

    private var switchLine: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                DeviceName(store: store, device: device)
                Text(verbatim: FlatWords.switchStatus(device, settingLevel: store.settingLevel[device.id], now: .now))
                    .font(AppFont.text(13)).foregroundStyle(on ? AppAccent.arestia.color : Ink.muted)
                    .contentTransition(.opacity)
            }
            Spacer(minLength: 8)
            if device.controls.contains("on"), !isEditing {
                PowerButton(isOn: on, busy: switchingPower, label: device.label) {
                    store.setFan(device.id, on: !on)
                }
                .disabled(settingLevel)
            }
        }
        .padding(.horizontal, 16)
    }

    private func levelPicker(_ levels: [String]) -> some View {
        ChoiceSegments(items: levels, chosen: device.selectedLevel, accessibilityName: { FlatWords.levelName($0) },
                       choose: { store.setLevel(device.id, level: $0) }) { level, isChosen in
            Text(verbatim: FlatWords.levelName(level))
                .font(AppFont.text(13, weight: isChosen ? .semibold : .medium))
                .multilineTextAlignment(.center)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Level"))
        .accessibilityValue(Text(verbatim: device.selectedLevel.map { FlatWords.levelName($0) } ?? ""))
        .disabled(settingLevel || switchingPower || !device.state.online)
    }
}

// MARK: - blinds

/// Every blind: its window with the fabric where it is (drag it to send it there), up / favourite / down, and stop
/// while it moves.
private struct BlindCard: View {
    let store: FlatStore

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(store.rollos.enumerated()), id: \.element.id) { index, rollo in
                if index > 0 { SettingsDivider() }
                BlindRow(store: store, rollo: rollo)
            }
        }
        .glassCard()
    }
}

private struct BlindRow: View {
    let store: FlatStore
    let rollo: Device

    var body: some View {
        let state = rollo.state
        let shown = store.shownPosition(of: rollo)
        HStack(alignment: .top, spacing: 16) {
            BlindWindow(position: shown, moving: state.moving, target: state.target,
                        onDrag: { store.drag(rollo.id, to: $0) },
                        onRelease: { store.setRollo(rollo.id, position: $0) },
                        onCancel: { store.endDrag(rollo.id) })
                .accessibilityElement()
                .accessibilityLabel(rollo.label)
                .accessibilityValue(Text(verbatim: FlatWords.rolloStatus(state)))
                .accessibilityAdjustableAction { direction in
                    let now = shown ?? 0
                    store.setRollo(rollo.id, position: direction == .increment ? now - 25 : now + 25)
                }
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    DeviceName(store: store, device: rollo)
                    Spacer(minLength: 6)
                }
                Text(verbatim: status)
                    .font(AppFont.text(13))
                    .foregroundStyle(state.moving != nil || store.dragging[rollo.id] != nil
                                     || store.pending[rollo.id] != nil ? AppAccent.arestia.color : Ink.muted)
                    .contentTransition(.opacity)
                    .padding(.top, 3)
                HStack(spacing: 8) {
                    if state.moving != nil {
                        MoveButton(symbol: "stop.fill", title: String(localized: "Stop"), prominent: true) {
                            store.moveRollo(rollo.id, .stop)
                        }
                    } else {
                        MoveButton(symbol: "chevron.up", title: String(localized: "Up")) { store.moveRollo(rollo.id, .up) }
                        if let favourite = state.favourite {
                            MoveButton(symbol: "star", title: FlatWords.percent(favourite)) {
                                store.moveRollo(rollo.id, .favourite)
                            }
                            .accessibilityLabel(Text("Favourite spot, \(FlatWords.percent(favourite))"))
                        }
                        MoveButton(symbol: "chevron.down", title: String(localized: "Down")) {
                            store.moveRollo(rollo.id, .down)
                        }
                    }
                }
                .padding(.top, 12)
                .disabled(!state.online)
            }
            // The long press only here: on the window it would hold up a drag that starts slowly. Lifted with a little
            // room around it, so the preview's rounded corners never cut into the name.
            .padding(8)
            .renamable(rollo, store: store)
            .padding(-8)
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .opacity(state.online ? 1 : 0.6)
        .accessibilityElement(children: .contain)
    }

    /// The finger's position while it drags; once let go, the position asked for as "Sending: …" until flatd answers
    /// (never as done); then flatd's own state.
    private var status: String {
        if let dragged = store.dragging[rollo.id] { return FlatWords.rolloStatus(rollo.state, position: dragged) }
        if let asked = store.pending[rollo.id] { return FlatWords.rolloPending(asked) }
        return FlatWords.rolloStatus(rollo.state)
    }
}
