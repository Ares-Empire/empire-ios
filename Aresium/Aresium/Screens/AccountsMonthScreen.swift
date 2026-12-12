import SwiftUI

/// The Accounts page (brief 426d, drafts 09/10/11/13 with the owner's A1 and B1): the graph of the accounts, the range,
/// "Accounts" with today's total or the change since the first month, the picked month's card, each account at that
/// month's end with its change, and what is not included. Every figure is `AccountsPage`'s, read from the engine; an
/// unavailable projection (an engine failure such as `reconciliationMismatch`) shows only that state.
struct AccountsMonthScreen: View {
    #if DEBUG
    /// `-openTypeBalance` has opened its sheet in this launch.
    @MainActor private static var debugOpenedSheet = false
    #endif
    let store: DashboardStore
    /// The month the page opened on (Numbers' month).
    let month: String
    let palette: Palette
    let band: AresiumBand
    /// "Type balance" and the pen of a typed balance: the typed-balance sheet for that account (brief 426d, step 2).
    var typeBalance: (String) -> Void = { _ in }
    /// The month picked on the page (a tap on the graph, VoiceOver's adjustable action); nil: the one it opened on.
    @State private var picked: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            DashboardStatus(store: store, palette: palette)
            WordmarkScrollView {
                if let page = store.accountsPage() {
                    // A month picked here that a later import took away falls back as Numbers' month does.
                    content(page, shown: page.opening(picked ?? month))
                } else if store.dashboard != nil {
                    EmptyMessage(text: String(localized: "Accounts unavailable"), palette: palette)
                        .accessibilityIdentifier("accountsUnavailable")
                }
            } band: { _ in band }
        }
        #if DEBUG
        .task {
            // Screenshots: `-openTypeBalance <text>` opens the typed-balance sheet of the first account whose name
            // contains the text, as its "Type balance" or its pen does.
            guard let text = LaunchArguments.value("-openTypeBalance"), !Self.debugOpenedSheet else { return }
            Self.debugOpenedSheet = true                    // once per launch
            for _ in 0..<80 where store.accountsPage() == nil { try? await Task.sleep(for: .milliseconds(100)) }
            try? await Task.sleep(for: .milliseconds(600))
            guard let page = store.accountsPage(),
                  let row = page.accountsAt(page.opening(picked ?? month))?.rows.first(where: {
                      $0.name.localizedCaseInsensitiveContains(text)
                  }) else { return }
            typeBalance(row.id)
        }
        #endif
    }

    private func content(_ page: AccountsPage, shown: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            chart(page, shown: shown)
            VStack(alignment: .leading, spacing: 4) {
                CapsLabel(text: page.range, color: palette.muted)
                let header = page.header
                // Ink: money kept is neither spent nor received, and this page has no side (the owner, 2026-12-12).
                HeadingAmount(title: String(localized: "Accounts"), color: palette.ink, amount: header.amount,
                              caption: header.caption, palette: palette)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)
            }
            .padding(.horizontal, 18).padding(.top, 6)
            if let card = page.card(shown) {
                MonthCard(card: card, palette: palette).padding(.horizontal, 18).padding(.top, 18)
            }
            if let accounts = page.accountsAt(shown) {
                AccountRows(accounts: accounts, palette: palette, typeBalance: typeBalance)
                    .padding(.horizontal, 18).padding(.top, 28)
            }
            if page.showsInvestments {
                VStack(alignment: .leading, spacing: 8) {
                    CapsLabel(text: String(localized: "Not included"), color: palette.muted)
                        .accessibilityAddTraits(.isHeader)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Investments").font(AppFont.text(15, weight: .semibold)).foregroundStyle(palette.ink)
                        Text(verbatim: page.investmentsNote).font(AppFont.text(12.5)).foregroundStyle(palette.secondary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .combine)
                }
                .padding(.horizontal, 18).padding(.top, 26)
            }
        }
        .padding(.bottom, 12)
    }

    /// The graph, its one line in the accent (the owner, 2026-12-12): a tap on a month shows that month's card and accounts,
    /// and VoiceOver steps through the months as an adjustable value.
    private func chart(_ page: AccountsPage, shown: String) -> some View {
        SeriesChart(points: page.chart, color: palette.accent, palette: palette, xTitle: String(localized: "Month"),
                    onPick: { index in if let key = page.key(at: index) { show(key) } },
                    axis: page.axis, marked: page.index(of: shown), signed: page.chartMode == .change,
                    showsXTitle: false)
            .frame(height: SeriesChart.dashboardHeight)
            // One element in place of the chart's own (Swift Charts reads an adjustable chart's value as "nan"): the
            // picked month and its point, as `AccountsPage.spoken(_:)` says it.
            .accessibilityRepresentation {
                Slider(value: Binding(get: { Double(page.keys.firstIndex(of: shown) ?? 0) },
                                      set: { if let key = page.key(at: Int($0.rounded())) { show(key) } }),
                       in: 0...Double(max(page.keys.count - 1, 1)), step: 1)
                    .accessibilityLabel(Text("Month"))
                    .accessibilityValue(Text(verbatim: page.spoken(shown)))
                    .accessibilityIdentifier("accountsChart")
            }
    }

    private func show(_ key: String) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { picked = key }
    }
}

/// The picked month's card (B1): Result, Savings & investing, Own transfers and Counted differently, a divider, and what
/// changed on the accounts; on the raised card of Numbers' two cards.
private struct MonthCard: View {
    let card: AccountsPage.Card
    let palette: Palette

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Ink.cardRadius, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            CapsLabel(text: card.heading, color: palette.muted).padding(.bottom, 6)
                .accessibilityAddTraits(.isHeader)
            ForEach(Array(card.lines.enumerated()), id: \.offset) { _, line in
                CardLine(line: line, strong: false, palette: palette).padding(.vertical, 9)
            }
            Rectangle().fill(palette.line).frame(height: 1).padding(.vertical, 7)
            CardLine(line: card.onAccounts, strong: true, palette: palette).padding(.top, 8)
        }
        .padding(EdgeInsets(top: 17, leading: 17, bottom: 18, trailing: 17))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { RaisedCard(shape: shape, palette: palette) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("accountsCard")
    }
}

/// A line of the card: its words with a smaller grey line beneath, the signed amount at the right (below the words at the
/// accessibility sizes, `RowColumns`). The last line is a little stronger.
private struct CardLine: View {
    let line: AccountsPage.Line
    let strong: Bool
    let palette: Palette

    var body: some View {
        RowColumns {
            VStack(alignment: .leading, spacing: 3) {
                WholeWords(line.title).font(AppFont.text(strong ? 15.5 : 15, weight: strong ? .bold : .medium))
                if let detail = line.detail {
                    Text(verbatim: detail).font(AppFont.text(12.5)).foregroundStyle(palette.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        } amount: {
            Text(verbatim: line.amount).font(AppFont.number(strong ? 17 : 15, weight: strong ? .bold : .semibold))
                .fixedSize()
        }
        .foregroundStyle(palette.ink)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: line.spoken))
    }
}

/// The accounts at the picked month's end (A1): the heading with that day (and how many are known), then each account:
/// its name and where its balance comes from, the balance or "Type balance", and the month's change beneath in grey.
private struct AccountRows: View {
    let accounts: AccountsPage.Accounts
    let palette: Palette
    let typeBalance: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            CapsLabel(text: accounts.heading, color: palette.muted).padding(.bottom, 4)
                .accessibilityAddTraits(.isHeader)
            ForEach(Array(accounts.rows.enumerated()), id: \.element.id) { offset, row in
                if offset > 0 { Rectangle().fill(palette.line).frame(height: 1) }
                AccountRow(row: row, palette: palette, typeBalance: { typeBalance(row.id) })
            }
        }
    }
}

private struct AccountRow: View {
    let row: AccountsPage.Row
    let palette: Palette
    let typeBalance: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        RowColumns {
            VStack(alignment: .leading, spacing: 3) {
                WholeWords(row.name).font(AppFont.text(15.5, weight: .semibold)).foregroundStyle(palette.ink)
                source
            }
            .fixedSize(horizontal: false, vertical: true)
        } amount: {
            VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 4) {
                if let balance = row.balance {
                    Text(verbatim: balance).font(AppFont.number(15.5, weight: .semibold)).foregroundStyle(palette.ink)
                        .fixedSize()
                } else {
                    Button(action: typeBalance) {
                        Text("Type balance").font(AppFont.text(14, weight: .medium)).foregroundStyle(palette.ink)
                            .lineLimit(1).fixedSize()
                            .padding(.horizontal, 14).frame(minHeight: 34)
                            .background { Capsule().fill(palette.chooserButton).overlay { Capsule().strokeBorder(palette.line) } }
                            .contentShape(Capsule())
                            .minimumTapArea()
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(verbatim: [row.name, String(localized: "Type balance")].joined(separator: ", ")))
                    .accessibilityIdentifier("typeBalance-\(row.id)")
                }
                Text(verbatim: row.change).font(AppFont.number(12.5, weight: .medium)).foregroundStyle(palette.secondary)
                    .fixedSize()
                    .accessibilityLabel(Text(verbatim: row.spokenChange))
            }
        }
        .padding(.vertical, 12)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("account-\(row.id)")
    }

    /// Where the balance comes from; with the pen while the account has a typed balance, also when the figure shown comes
    /// from a bank's file (review of 426d, #1): the pen opens the typed-balance sheet on it.
    @ViewBuilder private var source: some View {
        if row.editsTypedBalance {
            Button(action: typeBalance) {
                // The pen ends the words' last line, as they wrap at the larger sizes.
                Group {
                    if let line = row.sourceLine {
                        Text("\(Text(verbatim: line)) \(Text(Image(systemName: "pencil")))")
                    } else {
                        Text(Image(systemName: "pencil"))
                    }
                }
                .font(AppFont.text(12.5)).foregroundStyle(palette.secondary)
                .contentShape(Rectangle())
                .minimumTapArea()
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: [row.sourceLine, String(localized: "Edit your typed balance")]
                .compactMap { $0 }.joined(separator: ", ")))
            .accessibilityIdentifier("typedBalance-\(row.id)")
        } else if let line = row.sourceLine {
            Text(verbatim: line).font(AppFont.text(12.5)).foregroundStyle(palette.secondary)
        }
    }
}
