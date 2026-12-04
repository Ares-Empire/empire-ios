import SwiftUI

struct PhaseSheet: View {
    let store: FlatStore
    let id: String
    @State var editor: PhaseEditor
    @State private var confirmingDelete = false
    @State private var changedElsewhere = false
    @State private var problems: [String] = []
    @Environment(\.dismiss) private var dismiss

    private var canPreview: Bool {
        guard let deviceID = store.motionLight(id)?.light, let light = store.device(deviceID) else { return false }
        return light.state.on == false && light.state.online && !store.isWorkingOnLight(deviceID)
    }

    var body: some View {
        NavigationStack {
            Form {
                if changedElsewhere || !problems.isEmpty {
                    Section {
                        if changedElsewhere { Text("Changed elsewhere") }
                        ForEach(Array(problems.enumerated()), id: \.offset) { _, problem in
                            Text(verbatim: problem)
                        }
                    }
                    .foregroundStyle(StatusTone.issueColor)
                }
                if editor.canEdit {
                    fields.disabled(store.isWorkingOnMotion(id))
                }
            }
            .navigationTitle(editor.index == nil ? Text("Add phase") : Text("Edit phase"))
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
                        Button("Save") { save() }
                            .disabled(editor.phase.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                                      store.isWorkingOnMotion(id))
                    }
                }
            }
        }
        .interactiveDismissDisabled(store.isWorkingOnMotion(id))
        .undoBar(Binding(get: { store.offer }, set: { store.offer = $0 }), accent: .arestia)
        .confirmationDialog("Delete this phase?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { save(deleting: true) }
            Button("Cancel", role: .cancel) {}
        }
    }

    @ViewBuilder private var fields: some View {
        Section {
            TextField("Name", text: $editor.phase.name)
            timeWheel("From", time: $editor.phase.from)
            timeWheel("To", time: $editor.phase.to)
        }
        Section {
            Toggle("Motion turns the light on", isOn: $editor.phase.motion)
                .toggleStyle(EmpireSwitchStyle(accent: .arestia))
            BrightnessSlider(brightness: $editor.phase.brightness)
            Picker("Stays on after motion ends", selection: $editor.phase.stayOn) {
                ForEach(MotionWords.stayOnChoices(including: editor.storedStayOn), id: \.self) { seconds in
                    Text(verbatim: MotionWords.stayOnName(seconds)).tag(seconds)
                }
            }
            Text("The sensor already waits 1 minute").foregroundStyle(Ink.secondary)
            Toggle("Only when dark", isOn: $editor.phase.onlyWhenDark)
                .toggleStyle(EmpireSwitchStyle(accent: .arestia))
        }
        Section {
            Button("Show on the wall") {
                if let deviceID = store.motionLight(id)?.light {
                    store.previewBrightness(deviceID, editor.phase.brightness)
                }
            }
            .disabled(!canPreview)
            if editor.index != nil {
                Button("Delete", role: .destructive) { confirmingDelete = true }
            }
        }
    }

    private func timeWheel(_ title: LocalizedStringKey, time: Binding<String>) -> some View {
        let zone = TimeZone.gmt
        return DatePicker(title, selection: Binding(get: { MotionWords.wheelTime(time.wrappedValue) },
                                                     set: { time.wrappedValue = MotionWords.clock($0, timeZone: zone) }),
                          displayedComponents: .hourAndMinute)
            .datePickerStyle(.wheel)
            .environment(\.timeZone, zone)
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
