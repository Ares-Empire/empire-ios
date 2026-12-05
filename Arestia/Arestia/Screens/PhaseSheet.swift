import SwiftUI

/// One phase of a motion light's schedule, in the app's sheet style (the wall, glass cards, Cancel and Save in the bar;
/// at the accessibility text sizes the title heads the content, where it wraps).
/// flatd's problems with a save stand above the fields in the issue colour, as sentences. Then the name; From and To side
/// by side (one under the other at the largest text sizes); whether motion turns the light on, the brightness (the same
/// slider as Home's), how long it stays on after motion ends, and only when dark; Show on the wall, which lights the wall
/// at this brightness for 20 s while the light is off; Delete at the bottom, asked first.
struct PhaseSheet: View {
    let store: FlatStore
    let id: String
    @State var editor: PhaseEditor
    @State private var confirmingDelete = false
    @State private var changedElsewhere = false
    @State private var problems: [String] = []
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    private var lightID: String? { store.motionLight(id)?.light }
    private var light: Device? { lightID.flatMap { store.device($0) } }
    private var saving: Bool { store.isWorkingOnMotion(id) }
    private var title: Text { editor.index == nil ? Text("New phase") : Text("Edit phase") }

    private var canPreview: Bool {
        guard let lightID, let light else { return false }
        return light.state.on == false && light.state.online && !store.isWorkingOnLight(lightID)
    }

    /// Why Show on the wall can't be used now, in a few words.
    private var previewReason: String? {
        guard let light else { return nil }
        if !light.state.online { return String(localized: "Offline") }
        if light.state.on == true { return String(localized: "Only while the light is off") }
        return nil
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if typeSize.isAccessibilitySize {
                        // Between Cancel and Save the title would be cut ("Phase…"); here it wraps.
                        title.font(AppFont.text(24, weight: .bold)).foregroundStyle(Ink.primary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)
                            .padding(.horizontal, 4).padding(.top, 6)
                    }
                    if changedElsewhere || !problems.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            if changedElsewhere { WarningLine(text: String(localized: "Changed elsewhere")) }
                            ForEach(Array(problems.enumerated()), id: \.offset) { _, problem in
                                WarningLine(text: problem)
                            }
                        }
                        .padding(.horizontal, 4).padding(.top, 8)
                    }
                    if editor.canEdit {
                        fields.disabled(saving)
                    }
                }
                .padding(.horizontal, 18).padding(.bottom, 34)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .background { ProvinceWall(accent: .arestia) }
            // Short words: the title sits between Cancel and Save, and German's long ones were cut there. At the
            // accessibility sizes it heads the content instead.
            .navigationTitle(typeSize.isAccessibilitySize ? Text(verbatim: "") : title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if editor.canEdit {
                        Button("Cancel") { dismiss() }
                    } else {
                        Button("Done") { dismiss() }
                    }
                }
                if editor.canEdit {
                    ToolbarItem(placement: .confirmationAction) {
                        if saving {
                            ProgressView().tint(Ink.secondary)
                        } else {
                            Button("Save") { save() }
                                .disabled(editor.phase.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                }
            }
        }
        .tint(Ink.primary)
        .presentationDetents([.large])
        .presentationBackground(Ink.background)
        .interactiveDismissDisabled(saving)
        .undoBar(Binding(get: { store.offer }, set: { store.offer = $0 }), accent: .arestia)
    }

    @ViewBuilder private var fields: some View {
        TextField("", text: $editor.phase.name, prompt: Text("Name").foregroundStyle(Ink.muted))
            .font(AppFont.text(17, weight: .semibold)).foregroundStyle(Ink.primary)
            .textInputAutocapitalization(.sentences).autocorrectionDisabled()
            .submitLabel(.done)
            .padding(.horizontal, 16).frame(minHeight: 54)
            .glassCard()
            .accessibilityLabel(Text("Name"))
            .padding(.top, 14)

        times.padding(.top, 14)

        VStack(spacing: 0) {
            Toggle(isOn: $editor.phase.motion) {
                Text("Motion turns the light on").font(AppFont.text(15, weight: .medium)).foregroundStyle(Ink.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .toggleStyle(EmpireSwitchStyle(accent: .arestia))
            .padding(.horizontal, 16).padding(.vertical, 10).frame(minHeight: 56)
            SettingsDivider()
            VStack(alignment: .leading, spacing: 10) {
                Text("Brightness").font(AppFont.text(15, weight: .medium)).foregroundStyle(Ink.primary)
                BrightnessSlider(brightness: $editor.phase.brightness)
            }
            .padding(.horizontal, 16).padding(.vertical, 14)
            SettingsDivider()
            stayOn.padding(.horizontal, 16).padding(.vertical, 14)
            SettingsDivider()
            Toggle(isOn: $editor.phase.onlyWhenDark) {
                Text("Only when dark").font(AppFont.text(15, weight: .medium)).foregroundStyle(Ink.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .toggleStyle(EmpireSwitchStyle(accent: .arestia))
            .padding(.horizontal, 16).padding(.vertical, 10).frame(minHeight: 56)
        }
        .glassCard()
        .padding(.top, 14)

        VStack(spacing: 8) {
            Button {
                if let lightID { store.previewBrightness(lightID, editor.phase.brightness) }
            } label: {
                HStack(spacing: 8) {
                    if lightID.map({ store.isWorkingOnLight($0) }) == true {
                        ProgressView().tint(Ink.secondary)
                    } else {
                        Image(systemName: "lightbulb.max").font(.system(size: 15, weight: .semibold))
                    }
                    Text("Show on the wall")
                }
                // Wraps at the largest text sizes, never cut or shrunk (the style asks for one line).
                .lineLimit(3).minimumScaleFactor(1).multilineTextAlignment(.center)
                .padding(.vertical, 8)
            }
            .buttonStyle(FormButtonStyle(kind: .secondary, accent: .arestia))
            .disabled(!canPreview)
            if let previewReason {
                Text(verbatim: previewReason).font(AppFont.text(12.5)).foregroundStyle(Ink.muted)
                    .multilineTextAlignment(.center).frame(maxWidth: .infinity)
            }
        }
        .padding(.top, 22)

        if editor.index != nil {
            Button(role: .destructive) { confirmingDelete = true } label: { Text("Delete") }
                .buttonStyle(FormButtonStyle(kind: .destructive, accent: .arestia))
                // Asked from the button itself, so the question opens where the finger is.
                .confirmationDialog("Delete this phase?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                    Button("Delete", role: .destructive) { save(deleting: true) }
                    Button("Cancel", role: .cancel) {}
                }
                .padding(.top, 30)
        }
    }

    /// From and To as wheels, side by side where they fit.
    @ViewBuilder private var times: some View {
        let from = timeWheel("From", time: $editor.phase.from)
        let to = timeWheel("To", time: $editor.phase.to)
        Group {
            if typeSize.isAccessibilitySize {
                VStack(spacing: 0) {
                    from
                    SettingsDivider()
                    to
                }
            } else {
                HStack(spacing: 0) {
                    from
                    Rectangle().fill(Ink.line).frame(width: 1).padding(.vertical, 14)
                    to
                }
            }
        }
        .glassCard()
    }

    private func timeWheel(_ title: LocalizedStringKey, time: Binding<String>) -> some View {
        let zone = TimeZone.gmt
        return VStack(spacing: 0) {
            Text(title).font(AppFont.text(11, weight: .semibold)).textCase(.uppercase).tracking(1.3)
                .foregroundStyle(Ink.muted).accessibilityHidden(true)
            DatePicker(title, selection: Binding(get: { MotionWords.wheelTime(time.wrappedValue) },
                                                 set: { time.wrappedValue = MotionWords.clock($0, timeZone: zone) }),
                       displayedComponents: .hourAndMinute)
                .datePickerStyle(.wheel)
                .labelsHidden()
                .environment(\.timeZone, zone)
                // The wheels' own width is a whole screen's; each takes its column, its two wheels in the middle.
                .frame(minWidth: 0, maxWidth: .infinity)
                .clipped()
        }
        .padding(.top, 14).padding(.bottom, 4)
        .frame(minWidth: 0, maxWidth: .infinity)
    }

    /// The stay-on choices as small capsules, and the note that the sensor waits too.
    private var stayOn: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Stays on after motion ends").font(AppFont.text(15, weight: .medium)).foregroundStyle(Ink.primary)
                .fixedSize(horizontal: false, vertical: true)
            let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: typeSize.isAccessibilitySize ? 2 : 4)
            LazyVGrid(columns: columns, spacing: 0) {
                ForEach(MotionWords.stayOnChoices(including: editor.storedStayOn), id: \.self) { seconds in
                    Chip(title: MotionWords.stayOnName(seconds), chosen: editor.phase.stayOn == seconds) {
                        editor.phase.stayOn = seconds
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text("Stays on after motion ends"))
            Text("The sensor already waits 1 minute").font(AppFont.text(12.5)).foregroundStyle(Ink.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func save(deleting: Bool = false) {
        guard let schedule = editor.scheduleForSave(deleting: deleting) else { return }
        let revision = editor.revision
        Task {
            let result = await store.saveSchedule(id, schedule, revision: revision)
            switch result {
            case .saved:
                dismiss()
            case let .problems(problems):
                self.problems = problems.map { MotionWords.problem($0, in: schedule) }
            case .changedElsewhere:
                problems = []
                changedElsewhere = true
                editor.reload(store.motionLight(id))
            case .failed:
                break
            }
        }
    }
}
