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
        }
        .onAppear { store.refreshTurnOffKey() }
        .sheet(isPresented: $showsSetup) {
            AlarmTurnOffSetupScreen(store: store)
        }
    }

    private var unavailableStatus: String {
        store.activeRoute == .remote ? String(localized: "Set up at home") : String(localized: "Not set up")
    }
}

private struct AlarmTurnOffSetupScreen: View {
    let store: FlatStore
    @Environment(\.dismiss) private var dismiss
    @FocusState private var enteringCode: Bool
    @State private var code = ""
    @State private var result: AlarmTurnOffSetup?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Lets you turn the alarm off away from home, with Face ID. Ask for a setup code, enter it here.")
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
                        .disabled(store.isSettingUpTurnOff)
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
                        BusyLabel(text: Text("Set up"), busy: store.isSettingUpTurnOff)
                    }
                    .buttonStyle(FormButtonStyle(accent: .arestia, busy: store.isSettingUpTurnOff))
                    .disabled(AlarmTurnOffSetup.code(code).count != 8 || store.isSettingUpTurnOff || store.activeRoute != .home)
                }
                .padding(18)
            }
            .background { ProvinceWall(accent: .arestia) }
            .navigationTitle(Text("Turn off from anywhere"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .close) { dismiss() }
                        .disabled(store.isSettingUpTurnOff)
                }
            }
        }
        .tint(Ink.primary)
        .interactiveDismissDisabled(store.isSettingUpTurnOff)
    }

    private var problem: AlarmTurnOffSetup? { store.activeRoute == .home ? result : .homeRequired }

    private func submit() {
        enteringCode = false
        let submitted = AlarmTurnOffSetup.code(code)
        code = ""
        Task {
            let outcome = await store.setupTurnOffKey(code: submitted)
            if let outcome { result = outcome } else { dismiss() }
        }
    }
}
