import SwiftUI

// Money paid back on screen (brief 203; words and logic in `Model/PaybackPage.swift`): the section on a payment's page
// and the window that makes or changes a link. Quiet and optional (owner, 2026-11-02): one action in the secondary ink
// below what the page had, like its other quiet rows; nothing elsewhere asks for it. The app's own pieces only: the page's
// cards (the "All from" card's look), the pen beside what a tap changes, the search field, the change window's bar.
// Brief 206: the same window links several at once, opened from a payment's page or a selection's bar; its rows tick
// with the selection's circle, and the summary at its bottom (the selection bar's look) shows how the money goes.

/// The payment's page's section (after its rows and receipt, before the bank's own row): each link as a card that opens
/// the other payment, with the pen that changes its euros or removes it (also on the card's long press); one line on what
/// still counts; and, while the payment has euros free, the quiet action that makes a link. Nothing where the payment
/// cannot take part. The tour's paid back step rings all of it (`.payback`).
struct PaybackSection: View {
    let detail: TransactionDetail
    let links: PaybackLinks
    let palette: Palette
    /// The other payment's page, pushed on the page's own stack.
    let open: (String) -> Void

    var body: some View {
        let content = PaybackSectionContent(detail: detail, state: links.state)
        // While the state loads (off the main thread, brief 203: 69 ms on the sample, 417 ms at 5,000 payments) the
        // action's room is kept for a payment that will likely have it, so the bank's own row below does not jump.
        let waits = !links.isLoaded && content.action == nil && detail.currency == "EUR"
            && (Paybacks.cents(detail.paybackRest) ?? 0) > 0
        if !content.isEmpty || waits {
            VStack(alignment: .leading, spacing: 8) {
                if let heading = content.heading {
                    Text(verbatim: heading).font(AppFont.text(12, weight: .semibold)).foregroundStyle(palette.muted)
                        .accessibilityAddTraits(.isHeader)
                }
                ForEach(content.links) { link in
                    linkRow(link, direction: content.direction)
                }
                if let summary = content.summary {
                    Text(verbatim: summary).font(AppFont.text(12.5)).foregroundStyle(palette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("paybackSummary")
                }
                if let action = content.action {
                    Button { links.begin(detail: detail) } label: {
                        Label {
                            Text(verbatim: action).fixedSize(horizontal: false, vertical: true)
                        } icon: {
                            Image(systemName: "link").font(.system(size: 13, weight: .medium))
                        }
                        .font(AppFont.text(14, weight: .medium)).foregroundStyle(palette.secondary)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(links.isWorking)
                    .accessibilityIdentifier("paybackAction")
                } else if waits {
                    Color.clear.frame(height: 44).accessibilityHidden(true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .tourAnchor(content.isEmpty ? nil : .payback)
            .padding(.top, content.links.isEmpty ? 12 : 20)
        }
    }

    /// A link: the card opens the other payment; the pen beside it (as beside the name and the category) opens its
    /// euros with Remove link; the card's long press has both.
    private func linkRow(_ link: PaybackDetailLink, direction: PaybackDirection) -> some View {
        HStack(alignment: .center, spacing: 4) {
            if link.dormant == true {
                PaybackLinkCard(link: link, palette: palette)
                Button("Remove link", role: .destructive) {
                    Task { await links.remove(link, direction: direction) }
                }
                .frame(minHeight: 44)
            } else {
                Button { open(link.payment) } label: {
                    PaybackLinkCard(link: link, palette: palette)
                        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: PaybackWording.spokenLink(link, direction: direction)))
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("paybackLink")
                .contextMenu {
                    Button("Change amount", systemImage: "pencil") { links.edit(link, detail: detail) }
                    Button("Remove link", systemImage: "minus.circle", role: .destructive) {
                        Task { await links.remove(link, direction: direction) }
                    }
                }
                PenButton(label: Text(verbatim: PaybackWording.changeLink()), palette: palette) {
                    links.edit(link, detail: detail)
                }
                .accessibilityIdentifier("changePayback")
            }
        }
    }
}

/// A link on a payment's page, in the "All from" card's look: the other payment's name, its day and own amount, the
/// linked euros and the chevron of a row that opens a page.
struct PaybackLinkCard: View {
    let link: PaybackDetailLink
    let palette: Palette

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: link.place).font(AppFont.text(14.5, weight: .semibold)).lineLimit(1)
                Text(verbatim: link.dormant == true ? String(localized: "Payback paused") : PaybackWording.linkLine(link)).font(AppFont.text(12.5)).foregroundStyle(palette.muted)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(verbatim: Money.precise(link.linkedAmount)).font(AppFont.number(14, weight: .semibold)).fixedSize()
            if link.dormant != true {
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .medium)).foregroundStyle(palette.muted)
            }
        }
        .foregroundStyle(palette.ink)
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(palette.card, in: shape)
        .overlay(shape.stroke(palette.line))
        .contentShape(shape)
    }
}

// MARK: - the window

/// The window (a sheet over the payment's page, as the change window, or over a selection's list, brief 206): the other
/// side's payments, then the euros. New links start at the choice: this side's payment or group and the question, the
/// search field, the suggestions (or, while typing, what the search finds), each ticked or not with the selection's
/// circle; while anything is ticked the summary at the bottom shows how the money goes. One payment on each side goes on
/// to the euros (Next); several link at once (Link). A link being changed starts at its euros, with Remove link.
struct PaybackSheet: View {
    @Bindable var window: PaybackWindow
    let store: DashboardStore
    let palette: Palette

    var body: some View {
        NavigationStack {
            if window.isEditing {
                PaybackAmountStep(window: window, store: store, palette: palette, isRoot: true)
            } else {
                PaybackChoice(window: window, store: store, palette: palette)
                    .navigationDestination(isPresented: $window.showsAmount) {
                        PaybackAmountStep(window: window, store: store, palette: palette, isRoot: false)
                    }
            }
        }
        // As the change window: the bar keeps the system's font; the content sets the app's.
        .environment(\.font, nil)
        .tint(palette.ink)
        .interactiveDismissDisabled(window.isWorking)
        .task { await window.load() }
    }
}

/// The choice: this side, the question, the search, then the suggestions or the search's results to tick; the summary of
/// how the money goes at the bottom while anything is ticked.
private struct PaybackChoice: View {
    @Bindable var window: PaybackWindow
    let store: DashboardStore
    let palette: Palette
    @FocusState private var searching: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let summary = window.summary
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                heading
                Text(verbatim: PaybackWording.question(direction: window.direction, several: window.isSeveral))
                    .font(AppFont.text(13.5)).foregroundStyle(palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 12)
                if let problem = window.problem {
                    Text(verbatim: problem).font(AppFont.text(13)).foregroundStyle(palette.expenseText)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 8)
                }
                SearchField(text: $window.query, prompt: SearchPage.prompt(), palette: palette, focused: $searching)
                    .padding(.top, 14)
                list.padding(.top, 14)
            }
            .padding(20)
            .font(AppFont.text(14)).foregroundStyle(palette.ink)
        }
        .scrollDismissesKeyboard(.immediately)
        // How the money goes, under the list (it never moves the rows being ticked), fading in and out. Not while the
        // search has the keyboard: above it the panel would cover the results being ticked; it shows again as the
        // keyboard goes (a scroll, or Search).
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let summary, !searching {
                PaybackPlanPanel(summary: summary, palette: palette)
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: summary == nil || searching)
        .background { Wall(palette: palette) }
        .navigationTitle(Text(verbatim: PaybackWording.windowTitle(direction: window.direction)))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { confirm }
        }
        // The search waits a moment after the last key (each search reads the store's payments).
        .task(id: window.query) {
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            await window.search()
        }
        #if DEBUG
        .task { await debugLaunch() }
        #endif
    }

    /// This side: one payment's name and amount (brief 203), or the group's count and euros with what was left out.
    private var heading: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: window.heading.title).font(AppFont.text(20, weight: .bold))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(verbatim: window.heading.amount).font(AppFont.number(17, weight: .bold))
                .foregroundStyle(window.heading.isExpense ? palette.expenseText : palette.balance)
            if let leftOut = window.heading.leftOut {
                Text(verbatim: leftOut).font(AppFont.text(12.5)).foregroundStyle(palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
                    .accessibilityIdentifier("paybackLeftOut")
            }
        }
    }

    /// Next to the euros (one payment on each side), else Link: muted until it can, as the change window's Save.
    @ViewBuilder private var confirm: some View {
        if window.confirmsByAmount {
            Button { window.next() } label: {
                Text("Next").foregroundStyle(window.canNext ? palette.ink : palette.muted)
            }
            .disabled(!window.canNext)
            .accessibilityIdentifier("paybackNext")
        } else {
            Button { Task { await window.link() } } label: {
                if window.isWorking {
                    ProgressView().tint(palette.ink)
                } else {
                    Text("Link").foregroundStyle(window.canLink ? palette.ink : palette.muted)
                }
            }
            .disabled(!window.canLink)
            .accessibilityIdentifier("linkPaybacks")
        }
    }

    @ViewBuilder private var list: some View {
        let typed = window.query.trimmingCharacters(in: .whitespacesAndNewlines)
        if typed.isEmpty {
            if let choices = window.choices {
                let suggested = window.suggestions ?? []
                let found = choices.count - suggested.count
                if found > 0 { rows(Array(choices.prefix(found))).padding(.bottom, 14) }
                Text(verbatim: PaybackWording.suggestedHeading().uppercased()).font(AppFont.text(11, weight: .semibold))
                    .tracking(1.3).foregroundStyle(palette.muted)
                    .padding(.horizontal, 4).padding(.bottom, 2)
                    .accessibilityAddTraits(.isHeader)
                if suggested.isEmpty {
                    EmptyMessage(text: PaybackWording.noSuggestion(), palette: palette)
                } else {
                    rows(suggested)
                }
            } else {
                ProgressView().tint(palette.secondary).frame(maxWidth: .infinity).padding(24)
            }
        } else if let results = window.results, window.resultsQuery == typed {
            if results.isEmpty {
                EmptyMessage(text: PaybackWording.noMatch(typed), palette: palette)
            } else {
                rows(results)
            }
        } else {
            ProgressView().tint(palette.secondary).frame(maxWidth: .infinity).padding(24)
        }
    }

    /// Rows to tick, as a selecting list's: the circle at the left edge, the row lightly highlighted while ticked.
    private func rows(_ suggestions: [PaybackSuggestion]) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(suggestions) { suggestion in
                let mark = SelectionMark(ticked: window.isTicked(suggestion.id), palette: palette)
                Button { window.toggle(suggestion) } label: {
                    PaybackChoiceRow(suggestion: suggestion, store: store, palette: palette)
                        .selectionMark(mark)
                }
                .buttonStyle(.plain)
                .selectionTraits(mark)
                .accessibilityIdentifier("paybackChoice")
            }
        }
        .padding(.horizontal, -8)
    }

    #if DEBUG
    /// Screenshots: `-paybackSearch <text>` types it; `-paybackPick <text,text>` ticks, for each text, the first
    /// suggestion (or result) whose name contains it; one payment on each side then goes on to the euros (brief 203's
    /// screenshots) unless `-paybackStay`; `-paybackLink` then taps Link.
    private func debugLaunch() async {
        if let text = LaunchArguments.value("-paybackSearch") {
            try? await Task.sleep(for: .milliseconds(500))
            window.query = text
        }
        guard let texts = LaunchArguments.value("-paybackPick")?.split(separator: ",").map(String.init) else { return }
        var picked = 0
        for _ in 0..<40 {
            let shown = window.query.isEmpty ? window.choices : window.results
            if let shown {
                try? await Task.sleep(for: .milliseconds(500))
                for text in texts {
                    if let hit = shown.first(where: { $0.transaction.place.localizedCaseInsensitiveContains(text) }),
                       !window.isTicked(hit.id) {
                        window.toggle(hit)
                        picked += 1
                    }
                }
                break
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        guard picked > 0 else { return }
        let arguments = LaunchArguments.current
        if window.canNext, !arguments.contains("-paybackStay") {
            try? await Task.sleep(for: .milliseconds(300))
            window.next()
        } else if arguments.contains("-paybackLink") {
            try? await Task.sleep(for: .milliseconds(700))
            await window.link()
        }
    }
    #endif
}

/// A suggestion or result: its category's tile, its name, its day and what fits ("29 Oct · half"), what it has free when
/// part of it is linked already, and its own amount signed as a payment row.
private struct PaybackChoiceRow: View {
    let suggestion: PaybackSuggestion
    let store: DashboardStore
    let palette: Palette

    var body: some View {
        let transaction = suggestion.transaction
        let category = store.categoryLook(named: transaction.categoryName)
        HStack(spacing: 12) {
            CategoryTile(icon: category?.icon ?? "Tag", color: category?.color ?? SearchPage.noCategoryColor)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: transaction.place).font(AppFont.text(14.5, weight: .semibold)).lineLimit(1)
                line.font(AppFont.text(12.5)).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(verbatim: Money.transaction(transaction.amount)).font(AppFont.number(14))
                .foregroundStyle(transaction.amount < 0 ? palette.expenseText : palette.incomeText).fixedSize()
        }
        .foregroundStyle(palette.ink)
        .padding(.horizontal, 12).padding(.vertical, 11)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// The day in the quiet ink; what fits and what it has free a little stronger.
    private var line: Text {
        let day = PaybackWording.day(suggestion.transaction.date)
        var strong: [String] = []
        if let fit = suggestion.fit { strong.append(PaybackWording.fit(fit)) }
        let own = Paybacks.cents(abs(suggestion.transaction.amount)) ?? 0
        if Paybacks.cents(suggestion.state.rest) ?? 0 < own { strong.append(PaybackWording.free(suggestion.state.rest)) }
        guard !strong.isEmpty else { return Text(verbatim: day).foregroundStyle(palette.muted) }
        let rest = Text(verbatim: strong.joined(separator: " · ")).foregroundStyle(palette.secondary)
        return Text("\(Text(verbatim: day + " · ").foregroundStyle(palette.muted))\(rest)")
    }
}

/// How the money goes (brief 206), at the bottom of the choice while anything is ticked, in the selection bar's look (the
/// card colour over the wall's, the line on top): each expense in the order the euros reach it, oldest first, with what
/// it gets back on the right and under its name its day and "in full" or what stays open; then brief 205's sentence and
/// what stays open or stays income. More than three expenses scroll inside it. VoiceOver reads each row and the
/// sentences as text.
private struct PaybackPlanPanel: View {
    let summary: PaybackPlanSummary
    let palette: Palette
    /// More expenses than this scroll inside the panel.
    static let shownRows = 3

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if summary.rows.count > PaybackPlanPanel.shownRows {
                // About three and a half rows, so the cut says there is more.
                ScrollView { rows }.frame(height: 140).scrollBounceBehavior(.basedOnSize)
            } else {
                rows
            }
            Rectangle().fill(palette.line).frame(height: 1).padding(.vertical, 10).accessibilityHidden(true)
            Text(verbatim: summary.paidBack).font(AppFont.text(14, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("paybackPlanTotal")
            if let left = summary.left {
                Text(verbatim: left).font(AppFont.text(13)).foregroundStyle(palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
                    .accessibilityIdentifier("paybackPlanLeft")
            }
        }
        .foregroundStyle(palette.ink)
        .padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack { palette.background; palette.card }
                .overlay(alignment: .top) { Rectangle().fill(palette.line).frame(height: 1) }
                .ignoresSafeArea(edges: .bottom)
        }
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(summary.rows) { row in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: row.name).font(AppFont.text(13.5, weight: .semibold)).lineLimit(1)
                        Text(verbatim: row.line).font(AppFont.text(12)).foregroundStyle(palette.muted).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text(verbatim: Money.precise(row.amount)).font(AppFont.number(13.5, weight: .semibold))
                        .foregroundStyle(Paybacks.cents(row.amount) ?? 0 > 0 ? palette.ink : palette.muted)
                        .fixedSize()
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: row.spoken))
                .accessibilityIdentifier("paybackPlanRow")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// The euros: the two payments (the one that came in over the expense it pays back), the question, the field with the
/// suggestion's euros (or the link's), the most it can take, then Link (Save while a link is changed) in the bar.
private struct PaybackAmountStep: View {
    @Bindable var window: PaybackWindow
    let store: DashboardStore
    let palette: Palette
    /// A link being changed opens here: Cancel in the bar, Remove link under the field.
    let isRoot: Bool
    @FocusState private var typing: Bool
    @State private var doneTop: CGFloat?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let pick = window.pick {
                    pair(pick)
                    Text(verbatim: PaybackWording.amountQuestion()).font(AppFont.text(14.5, weight: .medium))
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 24)
                    field.padding(.top, 10)
                    Text(verbatim: PaybackWording.maximum(pick.maximum)).font(AppFont.text(12.5))
                        .foregroundStyle(window.check == .tooMuch ? palette.expenseText : palette.muted)
                        .padding(.top, 8)
                        .accessibilityIdentifier("paybackMaximum")
                    // Brief 206: what the typed euros leave open on the expense and as income, before Link.
                    if let after = window.afterAmount {
                        Text(verbatim: after).font(AppFont.text(12.5)).foregroundStyle(palette.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 4)
                            .accessibilityIdentifier("paybackAfterAmount")
                    }
                    if let problem = window.problem {
                        Text(verbatim: problem).font(AppFont.text(13)).foregroundStyle(palette.expenseText)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 10)
                    }
                    if window.isEditing {
                        Button(role: .destructive) { Task { await window.remove() } } label: {
                            Text("Remove link").font(AppFont.text(14, weight: .semibold))
                                .foregroundStyle(palette.expenseText)
                        }
                        .buttonStyle(.bordered).tint(palette.expenseText)
                        .disabled(window.isWorking)
                        .padding(.top, 28)
                        .accessibilityIdentifier("removePayback")
                    }
                } else {
                    ProgressView().tint(palette.secondary).frame(maxWidth: .infinity).padding(30)
                }
            }
            .padding(20)
            .font(AppFont.text(14)).foregroundStyle(palette.ink)
        }
        .scrollDismissesKeyboard(.interactively)
        .background { Wall(palette: palette) }
        .navigationTitle(Text("Amount")).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if isRoot {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            ToolbarItem(placement: .confirmationAction) {
                // Muted while it cannot link (nothing typed, too much, unchanged), as the change window's Save.
                Button { Task { await window.confirm() } } label: {
                    if window.isWorking {
                        ProgressView().tint(palette.ink)
                    } else {
                        (window.isEditing ? Text("Save") : Text("Link"))
                            .foregroundStyle(window.canConfirm ? palette.ink : palette.muted)
                    }
                }
                .disabled(!window.canConfirm)
                .accessibilityIdentifier("confirmPayback")
            }
        }
        .numberPadDone(typing, top: $doneTop) { typing = false }
        .task(id: window.pick?.other.id) {
            // The field ready once the step has come in (a field focused while it slides in loses the keyboard).
            guard window.pick != nil else { return }
            try? await Task.sleep(for: .milliseconds(450))
            #if DEBUG
            if let text = LaunchArguments.value("-paybackAmount") { window.debugType(text) }
            if LaunchArguments.current.contains("-paybackKeyboardDown") { return }
            #endif
            typing = true
        }
    }

    /// The payment that came in over the expense it pays back, as rows of a list in one card.
    private func pair(_ pick: PaybackPick) -> some View {
        // This side's one payment: the page's (its detail), or a selection's of one.
        let this = window.payment.map { PaybackParty(detail: $0, store: store) }
            ?? window.group?.payments.first.map { PaybackParty(transaction: $0.transaction, store: store) }
        let other: PaybackParty? = PaybackParty(transaction: pick.other, store: store)
        let (incoming, expense) = window.direction == .moneyIn ? (this, other) : (other, this)
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return VStack(spacing: 0) {
            if let incoming { PaybackPartyRow(party: incoming, palette: palette) }
            Rectangle().fill(palette.line).frame(height: 1).padding(.horizontal, 12).accessibilityHidden(true)
            if let expense { PaybackPartyRow(party: expense, palette: palette) }
        }
        .background(palette.card, in: shape)
        .overlay(shape.stroke(palette.line))
    }

    private var field: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return HStack(spacing: 8) {
            TextField(text: $window.amountText, prompt: Text(verbatim: ReceiptAmount.field(0)).foregroundStyle(palette.muted)) {
                Text("Amount")
            }
            .keyboardType(.decimalPad)
            .font(AppFont.number(20, weight: .semibold)).foregroundStyle(palette.ink)
            .focused($typing)
            .accessibilityIdentifier("paybackAmount")
            Text(verbatim: "€").font(AppFont.number(17, weight: .medium)).foregroundStyle(palette.muted)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 14).frame(minHeight: 48)
        .background(palette.card2, in: shape)
        .overlay(shape.strokeBorder(window.check == .tooMuch ? palette.expenseText : palette.line))
        .contentShape(shape)
        .onTapGesture { typing = true }
        .disabled(window.isWorking)
    }
}

/// One of the two payments of a link, as the amount step shows it.
private struct PaybackParty {
    let name: String
    let date: String
    let amount: Double
    let category: Category?
    let color: String

    init(detail: TransactionDetail, store: DashboardStore) {
        name = detail.place
        date = detail.bookingDate
        amount = detail.amount
        category = store.categoryLook(named: detail.category)
        color = detail.categoryColor
    }

    init(transaction: Transaction, store: DashboardStore) {
        name = transaction.place
        date = transaction.date
        amount = transaction.amount
        category = store.categoryLook(named: transaction.categoryName)
        color = category?.color ?? SearchPage.noCategoryColor
    }
}

private struct PaybackPartyRow: View {
    let party: PaybackParty
    let palette: Palette

    var body: some View {
        HStack(spacing: 12) {
            CategoryTile(icon: party.category?.icon ?? "Tag", color: party.category?.color ?? party.color)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: party.name).font(AppFont.text(14.5, weight: .semibold)).lineLimit(1)
                Text(verbatim: PaybackWording.day(party.date)).font(AppFont.text(12.5)).foregroundStyle(palette.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(verbatim: Money.transaction(party.amount)).font(AppFont.number(14))
                .foregroundStyle(party.amount < 0 ? palette.expenseText : palette.incomeText).fixedSize()
        }
        .foregroundStyle(palette.ink)
        .padding(.horizontal, 12).padding(.vertical, 11)
        .accessibilityElement(children: .combine)
    }
}

/// Beside a total (brief 314): how much money paid back the number leaves out, or still holds. Only where a link touches
/// that total, so it says nothing to someone who never links a payment.
struct PaybackNoteLine: View {
    let note: PaybackNote
    let palette: Palette

    var body: some View {
        // The link in the text's own line, so it stays at its first word where a larger text size wraps it.
        Text("\(Text(Image(systemName: "link")).font(.system(size: 10, weight: .medium))) \(Text(verbatim: note.text()))")
        .multilineTextAlignment(.trailing).fixedSize(horizontal: false, vertical: true)
        .font(AppFont.text(12.5)).foregroundStyle(palette.muted)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: note.text()))
        .accessibilityIdentifier("paybackNote")
    }
}
