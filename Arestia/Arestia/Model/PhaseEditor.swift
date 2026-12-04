import Foundation

/// A sheet edits the version that was visible when it opened, even as the stream reports later revisions.
struct PhaseEditor: Identifiable {
    let id = UUID()
    private(set) var schedule: MotionLight.Schedule
    let plan: String
    private(set) var index: Int?
    private(set) var revision: Int
    var phase: MotionLight.Phase
    private(set) var storedStayOn: Int
    private(set) var canEdit = true

    init(light: MotionLight, plan: String, index: Int?, revision: Int) {
        schedule = light.schedule
        self.plan = plan
        self.index = index
        self.revision = revision
        phase = index.flatMap { light.schedule.phase(plan: plan, index: $0) }
            ?? .init(name: "", from: "18:00", to: "21:00", motion: true, brightness: 10, stayOn: 30, onlyWhenDark: false)
        storedStayOn = phase.stayOn
    }

    func scheduleForSave(deleting: Bool) -> MotionLight.Schedule? {
        guard canEdit else { return nil }
        var changed = schedule
        var phases = changed.plans[plan] ?? []
        if deleting {
            guard let index, phases.indices.contains(index) else { return nil }
            phases.remove(at: index)
        } else {
            var phase = phase
            phase.name = phase.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !phase.name.isEmpty else { return nil }
            // Wheels keep edited times in HH:MM. A stored invalid time is also replaced by the time the wheel shows.
            phase.from = MotionWords.clock(MotionWords.wheelTime(phase.from), timeZone: .gmt)
            phase.to = MotionWords.clock(MotionWords.wheelTime(phase.to), timeZone: .gmt)
            if let index {
                guard phases.indices.contains(index) else { return nil }
                phases[index] = phase
            } else {
                phases.append(phase)
            }
        }
        changed.plans[plan] = phases
        return changed
    }

    mutating func reload(_ light: MotionLight?) {
        guard let light, light.schedule.isEditable, light.schedule.mode?.planKeys.contains(plan) == true,
              let revision = light.revision else {
            canEdit = false
            return
        }
        if let index {
            // Phases have no IDs. Only keep editing when the original phase can still be found unambiguously.
            guard let original = schedule.phase(plan: plan, index: index) else {
                canEdit = false
                return
            }
            let phases = light.schedule.plans[plan] ?? []
            let matches = phases.indices.filter { phases[$0] == original }
            guard matches.count == 1, let match = matches.first else {
                canEdit = false
                return
            }
            self.index = match
            phase = phases[match]
            storedStayOn = phase.stayOn
        }
        schedule = light.schedule
        self.revision = revision
    }
}
