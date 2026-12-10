import SwiftUI

/// The flat's alarm on Home, right under the status line (B423d; design 423, decisions 2, 3, 5 and 11): one compact
/// card that says what flatd's alarm is doing and offers the one or two things that make sense now. flatd decides
/// everything; nothing shows as done before flatd answered, and without a connection the state is unknown, never the
/// last one seen.
struct AlarmCard: View {
    let store: FlatStore
    let alarm: FlatAlarm
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let live = store.link == .live
        let state: FlatAlarm.State = live ? alarm.state : .unknown("")
        let urgent = state.isUrgent
        let actions = live ? AlarmWords.actions(alarm, route: store.activeRoute) : []
        let small = actions.count == 1 && actions.first != .acknowledge ? actions.first : nil
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                // The largest text sizes give the words the whole width (the words say the state).
                if !stacked { AlarmSymbol(state: state) }
                VStack(alignment: .leading, spacing: 3) {
                    title(state, urgent: urgent)
                    if live, let mode = AlarmWords.modeDetails(alarm) { details(mode) }
                    if live, let coverage = AlarmWords.coverageDetails(alarm, names: names) { details(coverage) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("arestia.home.alarm")
                if !stacked, let small { smallButton(small) }
            }
            if live, let trouble = AlarmWords.trouble(alarm, names: names) {
                WarningLine(text: trouble, symbol: "sensor.tag.radiowaves.forward").padding(.top, 12)
            }
            if let small, stacked { smallButton(small).padding(.top, 12) }
            if actions.count > 1 {
                let layout = stacked ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
                layout {
                    formButton(actions[0], primary: true)
                    formButton(actions[1], primary: false)
                }
                .padding(.top, 14)
            } else if actions.first == .acknowledge {
                formButton(.acknowledge, primary: true).padding(.top, 16)
            }
            if store.alarmOffNeedsHome, actions.contains(where: \.needsHome) { homeOnlyLine }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(accent: .arestia, raised: urgent, edge: urgent ? StatusTone.issueColor.opacity(0.7) : nil)
        .accessibilityElement(children: .contain)
    }

    /// The largest text sizes put a small button under the words instead of beside them.
    private var stacked: Bool { dynamicTypeSize >= .accessibility1 }

    private func names(_ id: String) -> String? { store.device(id)?.label }

    /// `state`: flatd's while live, else unknown (the words then say there is no connection).
    @ViewBuilder private func title(_ state: FlatAlarm.State, urgent: Bool) -> some View {
        let live = store.link == .live
        let tone: Color = if case .unknown = state { Ink.secondary } else if urgent { StatusTone.issueColor } else { Ink.primary }
        if state == .entry, let deadline = alarm.deadline {
            // The entry grace counts down each second, to flatd's deadline (flatd decides when it is over).
            TimelineView(.periodic(from: .now, by: 1)) { context in
                titleText(AlarmWords.title(alarm, live: live, names: names, now: context.date), tone: tone)
                    .accessibilityValue(Text(verbatim: AlarmWords.countdown(until: deadline, now: context.date)))
            }
        } else {
            titleText(AlarmWords.title(alarm, live: live, names: names, now: .now), tone: tone)
        }
    }

    private func titleText(_ text: String, tone: Color) -> some View {
        Text(verbatim: text)
            .font(AppFont.text(16.5, weight: .bold)).foregroundStyle(tone)
            .monospacedDigit()
            .fixedSize(horizontal: false, vertical: true)
    }

    private func details(_ text: String) -> some View {
        Text(verbatim: text)
            .font(AppFont.text(13)).foregroundStyle(Ink.secondary).lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func perform(_ action: AlarmAction) {
        if let mode = action.armMode { store.armAlarm(mode: mode) }
        else { store.disarmAlarm() }
    }

    private func enabled(_ action: AlarmAction) -> Bool {
        !(action.needsHome && store.alarmOffNeedsHome)
    }

    private func smallButton(_ action: AlarmAction) -> some View {
        AlarmSmallButton(title: action.title(), busy: store.isWorkingOnAlarm, enabled: enabled(action)) {
            perform(action)
        }
    }

    private func formButton(_ action: AlarmAction, primary: Bool) -> some View {
        let working = store.isWorkingOnAlarm
        let spinning = action == .acknowledge ? working : primary && store.isWorking(FlatStore.alarmKey)
        return Button { perform(action) } label: {
            wrapping(BusyLabel(text: Text(verbatim: action.title()), busy: spinning))
        }
        .buttonStyle(FormButtonStyle(kind: primary ? .primary : .secondary, accent: .arestia, busy: spinning))
        .disabled(working || !enabled(action))
    }

    /// A button's words wrap onto more lines at the largest text sizes instead of being cut or shrunk (the form
    /// button keeps one line, which fits everywhere else).
    private func wrapping(_ label: some View) -> some View {
        label
            .lineLimit(4).minimumScaleFactor(1)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, stacked ? 10 : 0)
    }

    private var homeOnlyLine: some View {
        Text(verbatim: AlarmWords.offNeedsHome())
            .font(AppFont.text(12.5)).foregroundStyle(Ink.muted)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 9)
    }
}

/// The alarm's mark: a shield, plain while off, in the ember while watching, in the issue colour for entry and alarm,
/// muted while unknown.
private struct AlarmSymbol: View {
    let state: FlatAlarm.State

    var body: some View {
        let (symbol, tone): (String, Color) = switch state {
        case .off: ("shield", Ink.secondary)
        case .exiting: ("shield.lefthalf.filled", AppAccent.arestia.color)
        case .armed: ("checkmark.shield.fill", AppAccent.arestia.color)
        case .entry, .alarm: ("exclamationmark.shield.fill", StatusTone.issueColor)
        case .unknown: ("shield.slash", Ink.muted)
        }
        ZStack {
            Circle().fill(state.isOn ? tone.opacity(0.15) : Ink.field)
            Image(systemName: symbol).font(.system(size: 18, weight: .semibold)).foregroundStyle(tone)
                .accessibilityHidden(true)
        }
        .frame(width: 42, height: 42)
        .accessibilityHidden(true)
    }
}

/// Turn on and Turn off: a quiet capsule beside the words (the card's one filled button is for entry and alarm).
private struct AlarmSmallButton: View {
    let title: String
    let busy: Bool
    var enabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            // Busy: a spinner over the words, so the button keeps its width and the words beside it don't wrap anew.
            Text(verbatim: title).font(AppFont.text(14, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
                .opacity(busy ? 0 : 1)
                .overlay { if busy { ProgressView().controlSize(.small).tint(Ink.secondary) } }
            .foregroundStyle(enabled ? Ink.primary : Ink.muted)
            .padding(.horizontal, 16).padding(.vertical, 8)
            .frame(minHeight: 44)
            .background { Capsule().fill(Ink.field) }
            .overlay { Capsule().strokeBorder(Ink.edge, lineWidth: 1) }
            .contentShape(Capsule())
        }
        .buttonStyle(PressedScale())
        .disabled(busy || !enabled)
        .accessibilityLabel(Text(verbatim: title))
    }
}
