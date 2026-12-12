import SwiftUI

struct AlarmTurnOffSection: View {
    let store: FlatStore
    @State private var showsSetup = false

    var body: some View {
        SettingsSection(String(localized: "Alarm")) {
            if let keyID = store.turnOffKeyID {
                SettingsRow(title: String(localized: "Turn off from anywhere"),
                            subtitle: store.turnOffNeedsSetup
                                ? String(localized: "Set up again at home") : String(localized: "On, this iPhone"),
                            value: keyID.fingerprint, trailing: .none)
            } else if store.activeRoute == .home {
                Button { showsSetup = true } label: {
                    SettingsRow(title: String(localized: "Turn off from anywhere"),
                                subtitle: store.turnOffNeedsSetup
                                    ? String(localized: "Set up again at home") : String(localized: "Not set up"))
                }
                .buttonStyle(SettingsRowStyle())
            } else {
                SettingsRow(title: String(localized: "Turn off from anywhere"),
                            subtitle: store.turnOffNeedsSetup
                                ? String(localized: "Set up again at home") : unavailableStatus,
                            trailing: .none)
            }
            SettingsDivider()
            PresenceSettings(store: store)
        }
        .onAppear { store.refreshTurnOffKey() }
        .sheet(isPresented: $showsSetup) {
            AlarmSetupScreen(store: store)
        }
    }

    private var unavailableStatus: String {
        store.activeRoute == .remote ? String(localized: "Set up at home") : String(localized: "Not set up")
    }
}

private struct PresenceSettings: View {
    let store: FlatStore
    @Environment(PresenceController.self) private var presence
    @State private var showsSetup = false

    var body: some View {
        let row = presence.row
        let enabled = row == .pair || (store.activeRoute == .home && row != .homeRequired)
        Button {
            if row == .pair { presence.pair() } else { showsSetup = true }
        } label: {
            SettingsRow(title: String(localized: "Recognise this iPhone"), subtitle: row.text(),
                        value: presence.fingerprint, trailing: enabled ? .push : .none)
        }
        .buttonStyle(SettingsRowStyle())
        .disabled(!enabled)
        .sheet(isPresented: $showsSetup) {
            AlarmSetupScreen(store: store, presence: presence)
        }
        #if DEBUG && targetEnvironment(simulator)
        .onAppear {
            if let state = LaunchArguments.value("-fakePresenceLink"), ["empty", "error"].contains(state) {
                showsSetup = true
            }
        }
        #endif
        if presence.extraBoards {
            SettingsDivider()
            Button { presence.removeExtraBoards() } label: {
                SettingsRow(title: String(localized: "Remove other boards"), trailing: .none, tint: StatusTone.issueColor)
            }
            .buttonStyle(SettingsRowStyle())
        }
    }
}

private struct AlarmSetupScreen: View {
    let store: FlatStore
    var presence: PresenceController?
    private var busy: Bool { presence?.busy ?? store.isSettingUpTurnOff }

    @Environment(\.dismiss) private var dismiss
    @FocusState private var enteringCode: Bool
    @State private var code = ""
    @State private var result: AlarmTurnOffSetup?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Group {
                        if presence != nil {
                            Text("Enter a setup code and pair the board to record when this iPhone is home. The alarm stays unchanged.")
                        } else {
                            Text("Lets you turn the alarm off away from home, with Face ID. Ask for a setup code, enter it here.")
                        }
                    }
                        .font(AppFont.text(15)).foregroundStyle(Ink.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    TextField("", text: $code, prompt: Text("Setup code").foregroundStyle(Ink.muted))
                        .font(AppFont.number(16)).foregroundStyle(Ink.primary)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .keyboardType(.asciiCapable)
                        .textContentType(nil)
                        .focused($enteringCode)
                        .accessibilityLabel(Text("Setup code"))
                        .padding(.horizontal, 16).frame(minHeight: 52).glassCard()
                        .disabled(busy)
                        .onChange(of: code) { _, value in
                            let normalized = AlarmTurnOffSetup.code(value)
                            // Keep the in-progress edit intact until it contains a complete code.
                            if normalized.count == 8, normalized != value { code = normalized }
                            if !value.isEmpty { result = nil }
                        }
                    if let message = problem?.message {
                        FormProblem(text: message)
                    }
                    Button(action: submit) {
                        BusyLabel(text: Text("Set up"), busy: busy)
                    }
                    .buttonStyle(FormButtonStyle(accent: .arestia, busy: busy))
                    .disabled(AlarmTurnOffSetup.code(code).count != 8 || busy || store.activeRoute != .home)
                }
                .padding(18)
            }
            .background { ProvinceWall(accent: .arestia) }
            .navigationTitle(presence == nil ? Text("Turn off from anywhere") : Text("Recognise this iPhone"))
            #if DEBUG && targetEnvironment(simulator)
            .onAppear {
                if presence != nil, LaunchArguments.value("-fakePresenceLink") == "error" { result = .wrongCode }
            }
            #endif
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .close) { dismiss() }
                        .disabled(busy)
                }
            }
        }
        .tint(Ink.primary)
        .interactiveDismissDisabled(busy)
    }

    private var problem: AlarmTurnOffSetup? { store.activeRoute == .home ? result : .homeRequired }

    private func submit() {
        enteringCode = false
        let submitted = AlarmTurnOffSetup.code(code)
        code = ""
        Task {
            let outcome: AlarmTurnOffSetup?
            if let presence { outcome = await presence.setup(code: submitted) }
            else { outcome = await store.setupTurnOffKey(code: submitted) }
            if let outcome { result = outcome } else { dismiss() }
        }
    }
}
