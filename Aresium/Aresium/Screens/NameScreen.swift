import SwiftUI

/// A name's page (brief 44): every payment of one name over all months, from a payment's "All from <name>" line, its
/// row's swipe left or its long press. Pushed on the dashboard's stack (`DashboardRoute.name`), under the header with the
/// name as its title, so the header's arrow and the back swipe go back. The totals (money out; in only when there is
/// any) and the count, the switch that adds the name up in every category (brief 53), the graph above the months as on a
/// category's page, then the months with payments as a category's months (brief 55, the owner: "make each month just as
/// the other months"): a month's row or its point on the graph opens that month's payments of the name
/// (`NameMonthScreen`). The numbers come from `NamePage`, built once per dashboard (`DashboardStore.namePage`).
struct NameScreen: View {
    let route: PaymentNameRoute
    let store: DashboardStore
    let palette: Palette
    let band: AresiumBand
    /// The graph above the months, drawn as a category's page draws it (`DashboardLayout.showsMonthsGraph`).
    var showsGraph = true
    /// The rows' long press (`DashboardStack.shortcuts`): the payments under "Not counted".
    var shortcuts = true
    let pick: (DashboardRoute) -> Void
    /// The name's pages on the stack show another name in place (`DashboardStack.follow`).
    let follow: (_ from: PaymentNameRoute, _ to: PaymentNameRoute) -> Void
    @State private var opened: Transaction?
    @State private var menu = PaymentRowMenu()

    var body: some View {
        VStack(spacing: 0) {
            DashboardStatus(store: store, palette: palette)
            WordmarkScrollView {
                if let page = store.namePage(route.key) {
                    content(page)
                } else if store.dashboard != nil {
                    EmptyMessage(text: String(localized: "No payments with this name any more."), palette: palette)
                }
            } band: { _ in band }
            .refreshable { await store.reload() }.scrollBounceBehavior(.always)
        }
        .paymentListSheets(menu, store: store, palette: palette, selection: $opened, namePage: route.key, pick: pick,
                           closed: settle)
    }

    /// A window of a payment under "Not counted" closed: the page follows a rename that took the name along.
    private func settle(_ id: String) {
        let payment = store.dashboard?.transactions.first { $0.id == id }
        if let next = NamePageStep(after: payment, route: route, month: nil, groups: store.dashboard?.nameGroups).follow {
            follow(route, next)
        }
    }

    private func content(_ page: NamePage) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            totals(page).padding(.horizontal, 18).padding(.top, 6).padding(.bottom, 8)
            // Brief 53: this name added up in every category's payments (phone mode, where names are).
            if store.offersSums {
                NameSumSwitch(key: route.key, sums: store.sums, palette: palette)
                    .padding(.horizontal, 12).padding(.top, 2).padding(.bottom, 6)
            }
            // A name with nothing counted (brief 387) has no line to draw.
            if showsGraph && page.count > 0 {
                // Its one line in its category's colour where all its payments are in one, as a category's page (v3, the
                // owner, 2026-12-12); a name in several categories keeps the accent.
                SeriesChart(points: page.chart, color: page.inOneCategory ? palette.categoryLine(page.category.color) : palette.accent,
                            palette: palette, xTitle: String(localized: "Month"),
                            onPick: { index in
                                guard let months = store.dashboard?.months, months.indices.contains(index) else { return }
                                open(months[index].key, page: page)
                            }, showsXTitle: false)
                .frame(height: SeriesChart.dashboardHeight)
            }
            LazyVStack(spacing: 0) {
                // Newest first and without the repeated tile, as a category's months.
                let maximum = page.months.map(\.total).max() ?? 0
                ForEach(page.months.reversed()) { row in
                    Button { open(row.month.key, page: page) } label: {
                        ValueRow(title: row.month.title(), category: nil, total: row.total, maximum: maximum,
                                 palette: palette, amount: otherSide(row, page: page), quiet: row.month.partial)
                    }
                    .buttonStyle(.plain)
                }
                // Brief 387: its payments in Own transfers and Savings & investing, in none of the numbers above.
                if !page.notCounted.isEmpty {
                    if page.count > 0 {
                        Rectangle().fill(palette.grid).frame(height: 1).padding(.horizontal, 12).padding(.vertical, 6)
                    }
                    NotCountedHeading(palette: palette).padding(.top, 10).padding(.bottom, 2)
                    ForEach(page.notCounted) { payment in
                        PaymentRow(transaction: payment.transaction, store: store, menu: menu, shortcuts: shortcuts,
                                   namePage: route.key) {
                            opened = $0
                        } label: {
                            NotCountedPaymentLabel(payment: payment, palette: palette)
                        }
                    }
                }
            }
            .padding(.horizontal, 12).padding(.top, 8)
        }
    }

    /// The count and the time span over the money out (and in, when there is any), as the start screen's heading.
    private func totals(_ page: NamePage) -> some View {
        let both = page.moneyOut > 0 && page.moneyIn > 0
        return VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: NameWording.pageLine(count: page.count > 0 ? page.count : page.notCounted.count,
                                                range: page.range).uppercased())
                .font(AppFont.text(11, weight: .semibold)).tracking(1.3).foregroundStyle(palette.muted)
            // A name that counts nothing (brief 203: all of it paid back) shows its own side at 0; one with only
            // payments that count nowhere (brief 387) shows no total.
            if page.count == 0 {
                EmptyView()
            } else if page.moneyOut > 0 || (page.moneyIn == 0 && page.spends) {
                amount(String(localized: "Spent"), page.moneyOut, size: 21)
            }
            if page.count > 0, page.moneyIn > 0 || (page.moneyOut == 0 && !page.spends) {
                amount(String(localized: "Received"), page.moneyIn, size: both ? 17 : 21)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// "Spent €1,234.56": the word in ink, as its amount (the calmer look: the heading's word says the direction, so it
    /// needs no red or green, as Income and Expenses on Numbers).
    private func amount(_ title: String, _ value: Double, size: CGFloat) -> some View {
        HeadingAmount(title: title, color: palette.ink, amount: Money.precise(value), size: size, palette: palette)
    }

    /// A month with only money the other way (a refund of a name that spends): its row writes that money, signed and
    /// coloured as its payment's row, where the empty bar would say nothing.
    private func otherSide(_ row: NamePage.MonthAmount, page: NamePage) -> Text? {
        guard row.total == 0, row.other > 0 else { return nil }
        return Text(verbatim: NameWording.otherSide(row.other, spends: page.spends))
            .foregroundStyle(page.spends ? palette.incomeText : palette.expenseText)
    }

    /// A month's row or graph point: that month's payments of the name, on a page of their own (a month without any
    /// has no row, and its point opens nothing).
    private func open(_ month: String, page: NamePage) {
        guard page.month(month) != nil else { return }
        pick(DashboardRoute(name: route, month: month))
    }
}

/// A name's payments in one month (brief 55): pushed from a month's row or the graph on the name's page, under the
/// header with the name as its title and the month as the line under it ("Oct 2026 · payments", as a category's month
/// list), so the arrow and the back swipe go back to the name's page. Its rows are a category's month list's
/// (`PaymentRow`: the tap opens the payment's page, the long press, the swipe with All, which goes back to the name's
/// page below), without Add up: every row has the same name. The rows come from `NamePage`, built once per dashboard.
/// A payment renamed or moved from here: the name's pages follow a rename that takes the name along
/// (`NamePageStep`), and the page goes back one page when the month has no payments of the name left.
struct NameMonthScreen: View {
    let route: PaymentNameRoute
    /// `YYYY-MM`.
    let month: String
    let store: DashboardStore
    let palette: Palette
    let band: AresiumBand
    /// The rows' long press and swipe (`DashboardStack.shortcuts`).
    var shortcuts = true
    let pick: (DashboardRoute) -> Void
    /// The name's pages on the stack show another name in place (`DashboardStack.follow`).
    let follow: (_ from: PaymentNameRoute, _ to: PaymentNameRoute) -> Void
    /// One page back: the month has no payments of the name left.
    let back: () -> Void
    @State private var opened: Transaction?
    @State private var menu = PaymentRowMenu()

    var body: some View {
        let rows = store.namePage(shownRoute.key)?.month(month)?.rows ?? []
        VStack(spacing: 0) {
            DashboardStatus(store: store, palette: palette)
            WordmarkScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(rows) { row in
                        PaymentRow(row: row, store: store, palette: palette, menu: menu, shortcuts: shortcuts,
                                   allFrom: pick) {
                            opened = $0
                        }
                    }
                    if rows.isEmpty && store.dashboard != nil {
                        EmptyMessage(text: String(localized: "No transactions this month."), palette: palette)
                    }
                }
                .padding(.horizontal, 12).padding(.top, 8)
            } band: { _ in band }
            .refreshable { await store.reload() }.scrollBounceBehavior(.always)
            .closesRowSwipe($menu.openRow)          // as the month's list: a scroll closes an open row
        }
        .paymentListSheets(menu, store: store, palette: palette, selection: $opened, pick: pick, closed: settle)
    }

    /// While a payment opened here has just taken the whole name elsewhere (its shop renamed), the page already shows
    /// the new name's payments under the open window; the stack follows once it closes (`settle`).
    private var shownRoute: PaymentNameRoute {
        guard let dashboard = store.dashboard, dashboard.nameGroups?[route.key] == nil, let id = menu.lastOpened,
              let next = route.following(dashboard.transactions.first { $0.id == id }, groups: dashboard.nameGroups)
        else { return route }
        return next
    }

    /// A row's page, change sheet or Edit window closed: follow a rename that took the name along, and go back when the
    /// month has no payments of the name left.
    private func settle(_ id: String) {
        let payment = store.dashboard?.transactions.first { $0.id == id }
        let step = NamePageStep(after: payment, route: route, month: month, groups: store.dashboard?.nameGroups)
        if let next = step.follow { follow(route, next) }
        if step.back { back() }
    }
}
