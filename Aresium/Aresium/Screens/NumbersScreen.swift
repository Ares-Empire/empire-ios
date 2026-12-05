import SwiftUI

/// The start screen of the layout Numbers (brief 390): one month as a big result with its income and expenses, then every
/// month with its result, which a tap shows above. Accounts are to come between the cards and the months, and the result
/// is to become a way to them: both are pieces of their own here for that.
struct NumbersScreen: View {
    let store: DashboardStore
    let palette: Palette
    /// Current, or as it opens (a card of the chooser).
    var scope = DashboardScope.current
    let band: AresiumBand
    var openGuide: (() -> Void)? = nil
    var openCategories: (() -> Void)? = nil
    var rest = StartRest.unkept
    let pick: (DashboardRoute) -> Void
    @State private var position = ScrollPosition(edge: .top)
    /// The numbers are scrolled out of sight, if only in part: a month picked then brings them back.
    @State private var numbersAway = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let top: CGFloat = 30

    var body: some View {
        VStack(spacing: 0) {
            DashboardStatus(store: store, palette: palette)
            ScrollViewReader { proxy in
                WordmarkScrollView {
                    content
                } band: { _ in band }
                .refreshable { await store.reload() }.scrollBounceBehavior(.always)
                .scrollPosition($position)
                .onScrollGeometryChange(for: Bool.self) { GraphMotion.offset($0) > Self.top } action: { _, away in
                    numbersAway = away
                }
                .rests(rest, on: .expenses, position: $position)
                .tourScrollsToTarget()
                #if DEBUG
                .task(id: store.dashboard == nil) {
                    guard store.dashboard != nil, !rest.isPicture else { return }
                    // Screenshots, as on the other start pages: `-scrollToEnd`, `-scrollGraph <points>`.
                    try? await Task.sleep(for: .milliseconds(300))
                    if LaunchArguments.current.contains("-scrollToEnd") { proxy.scrollToWordmark() }
                    if let points = LaunchArguments.value("-scrollGraph").flatMap(Double.init) { position.scrollTo(y: points) }
                }
                #endif
            }
        }
    }

    @ViewBuilder private var content: some View {
        if let months = store.resultMonths {
            if let month = store.month(scope), let result = store.result(scope) {
                VStack(spacing: 0) {
                    MonthNumber(month: month, result: result, lastPayment: months.lastPayment, palette: palette)
                        .padding(.horizontal, 18).padding(.top, Self.top)
                    SideCards(result: result, palette: palette) { pick(DashboardRoute(monthPage: month.key, side: $0)) }
                        .padding(.horizontal, 18).padding(.top, 46)
                    // Brief 215: while no category is chosen, the way to them.
                    if let openCategories, store.waitsForCategories {
                        CategoriesCard(palette: palette, open: openCategories).padding(.horizontal, 18).padding(.top, 18)
                    }
                    MonthsList(months: months, names: store.dashboard?.months ?? [], shown: month.key, palette: palette,
                               openOverview: { pick(.overview()) }, show: show)
                        .padding(.top, 30)
                }
            } else {
                EmptyMessage(text: String(localized: "No payments recorded."), palette: palette)
                if let openGuide { GuideLink(tint: palette.secondary, action: openGuide).padding(.top, -14) }
            }
        }
    }

    /// A month of the list: its numbers above, in place.
    private func show(_ month: String) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { store.showCurrent(month: month) }
        guard numbersAway else { return }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) { position.scrollTo(edge: .top) }
    }
}

// MARK: - the month in numbers

/// The month, its result as the screen's one big number, and what the number is.
private struct MonthNumber: View {
    let month: Month
    let result: MonthResult
    /// The running month's newest bank payment.
    let lastPayment: String?
    let palette: Palette

    var body: some View {
        let title = ResultWording.month(month)
        let caption = ResultWording.caption(running: month.partial, lastPayment: lastPayment)
        VStack(spacing: 0) {
            CapsLabel(text: title, color: palette.secondary)
            BigNumber(text: Money.signedTotal(result.value))
                .foregroundStyle(month.partial ? palette.secondary : palette.ink)
                .padding(.top, 10)
            Text(verbatim: caption).font(AppFont.text(15, weight: .semibold)).foregroundStyle(palette.secondary)
                .padding(.top, -2)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: [title, caption, ResultWording.spoken(result.value)].joined(separator: ", ")))
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("monthNumber")
    }
}

/// An amount as large as its room lets it stand on one line, up to 72 pt. It does not grow with the text size: larger it
/// would not fit, and the amounts on the cards stop growing below it.
private struct BigNumber: View {
    let text: String
    private static let sizes = stride(from: CGFloat(72), through: 36, by: -4)

    var body: some View {
        ZStack {
            // The largest size's height, so a longer amount moves nothing below it.
            number("0", 72).hidden()
            ViewThatFits(in: .horizontal) {
                ForEach(Array(Self.sizes), id: \.self) { number(text, $0).lineLimit(1) }
            }
        }
        .dynamicTypeSize(.large)
    }

    /// The figures stand closer than the font sets them, the sign keeps its distance.
    private func number(_ text: String, _ size: CGFloat) -> Text {
        let sign = text.prefix { !$0.isNumber && $0 != "€" }
        let figures = Text(verbatim: String(text.dropFirst(sign.count))).tracking(-size / 24)
        return Text("\(Text(verbatim: String(sign)).tracking(size / 24))\(figures)").font(AppFont.number(size, weight: .bold))
    }
}

/// Income and expenses as two cards, beside each other while both amounts fit. A tap opens the month's page on that side.
private struct SideCards: View {
    let result: MonthResult
    let palette: Palette
    let open: (DashboardSide) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(spacing: 12) { cards }
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { cards }
                VStack(spacing: 12) { cards }
            }
        }
    }

    private var cards: some View {
        ForEach(ThreeNumbers.sides, id: \.self) { side in
            SideCard(side: side, amounts: ThreeNumbers.sides.map(amount), amount: amount(side), palette: palette) { open(side) }
                .tourAnchor(side == .expenses ? .expensesCard : nil)
        }
    }

    private func amount(_ side: DashboardSide) -> String { Money.total(side == .income ? result.income : result.expense) }
}

private struct SideCard: View {
    let side: DashboardSide
    /// Both cards' amounts: each keeps room for the longer one, so the two are equally wide.
    let amounts: [String]
    let amount: String
    let palette: Palette
    let open: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        Button(action: open) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(verbatim: side.title).font(AppFont.text(15, weight: .bold))
                        .foregroundStyle(side == .income ? palette.incomeText : palette.expenseText)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .medium)).foregroundStyle(palette.muted)
                }
                ZStack(alignment: .leading) {
                    ForEach(amounts, id: \.self) { number($0).lineLimit(1).hidden() }
                    number(amount)
                }
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            }
            .padding(EdgeInsets(top: 15, leading: 16, bottom: 15, trailing: 14))
            .frame(maxWidth: .infinity, alignment: .leading)
            .background { shape.fill(palette.raisedCard.shadow(.drop(color: palette.cardShadow, radius: 13, y: 10))) }
            .overlay { shape.strokeBorder(palette.raisedEdge) }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: [side.title, amount].joined(separator: ", ")))
        .accessibilityIdentifier("card-" + side.rawValue)
    }

    private func number(_ text: String) -> some View {
        WholeWords(text).font(AppFont.number(24, weight: .bold)).foregroundStyle(palette.ink)
    }
}

// MARK: - the months

/// Every month with its result, newest first, and the way to Overview.
private struct MonthsList: View {
    let months: ResultMonths
    /// The dashboard's months, for their names.
    let names: [Month]
    /// The month the numbers above are of.
    let shown: String
    let palette: Palette
    let openOverview: () -> Void
    let show: (String) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var width: CGFloat = 0

    private static let margin: CGFloat = 12

    var body: some View {
        let byKey = Dictionary(names.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        let columns = ResultColumns(width: width - 4 * Self.margin, names: names.map { CurrentMonthWording.other($0) },
                                    amounts: months.years.flatMap(\.rows).map { Money.signedTotal($0.result.value) },
                                    typeSize: typeSize)
        VStack(spacing: 0) {
            heading.padding(.horizontal, 18).padding(.bottom, 8)
            LazyVStack(spacing: 0) {
                ForEach(months.years) { year in
                    if year.hasHeading {
                        CapsLabel(text: String(year.year), color: palette.muted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, Self.margin).padding(.top, 18).padding(.bottom, 6)
                            .accessibilityAddTraits(.isHeader)
                    }
                    ForEach(year.rows) { row in
                        if let month = byKey[row.month] {
                            ResultRow(month: month, result: row.result, scale: months.scale, columns: columns,
                                      picked: row.month == shown, palette: palette) { show(row.month) }
                                .tourAnchor(.month(row.month))
                        }
                    }
                }
            }
            .padding(.horizontal, Self.margin)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    private var heading: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                title.lineLimit(1)
                Spacer(minLength: 8)
                overview.lineLimit(1)
            }
            VStack(alignment: .leading, spacing: 8) {
                title
                overview
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var title: some View {
        CapsLabel(text: String(localized: "Months"), color: palette.muted).accessibilityAddTraits(.isHeader)
    }

    private var overview: some View {
        Button(action: openOverview) { CapsLink(text: String(localized: "Overview"), palette: palette) }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Overview"))
            .accessibilityIdentifier("overview")
            .tourAnchor(.overview)
    }
}

/// The months' columns, the same in every row: the amounts as wide as the longest, the bars up to 128 pt of what the names
/// leave. Where the text leaves them too little the bars go, and at the accessibility sizes the amount stands under the name.
struct ResultColumns: Equatable {
    /// The bars' width; nil: none.
    let bars: CGFloat?
    let amounts: CGFloat
    static let spacing: CGFloat = 12
    static let least: CGFloat = 56, most: CGFloat = 128

    init(width: CGFloat, names: [String], amounts: [String], typeSize: DynamicTypeSize) {
        let name = LongestWord.line(names, size: 14.5, at: typeSize)
        self.amounts = LongestWord.line(amounts, name: AppFont.numberName, size: 13.5, at: typeSize)
        let room = width - name - self.amounts - 2 * Self.spacing
        bars = typeSize.isAccessibilitySize || room < Self.least ? nil : min(room, Self.most)
    }
}

/// A month: its name, its result as a bar from the one line all rows share, and as an amount. The running month stands
/// quietly and has no bar, as its result isn't final.
private struct ResultRow: View {
    let month: Month
    let result: MonthResult
    let scale: ResultScale
    let columns: ResultColumns
    let picked: Bool
    let palette: Palette
    let show: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        Button(action: show) {
            Group {
                if let bars = columns.bars {
                    HStack(spacing: ResultColumns.spacing) {
                        name.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                        bar.frame(width: bars)
                        amount.frame(width: columns.amounts, alignment: .trailing)
                    }
                } else {
                    RowColumns { name } amount: { amount }.padding(.vertical, 8)
                }
            }
            .padding(.horizontal, 12).frame(minHeight: 44)
            .background {
                if picked { shape.fill(palette.pickedRow).overlay { shape.strokeBorder(palette.pickedEdge) } }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: ResultWording.spoken(month, result: result)))
        .accessibilityHint(Text("Shows its numbers above."))
        .accessibilityAddTraits(picked ? .isSelected : [])
        .accessibilityIdentifier("month-" + month.key)
    }

    private var name: some View {
        Text(verbatim: CurrentMonthWording.other(month)).font(AppFont.text(14.5, weight: .semibold))
            .foregroundStyle(month.partial ? palette.secondary : palette.ink)
    }

    private var amount: some View {
        Text(verbatim: Money.signedTotal(result.value)).font(AppFont.number(13.5))
            .foregroundStyle(month.partial ? palette.secondary : palette.ink).lineLimit(1).fixedSize()
    }

    /// The line runs through the rows; the bar goes from it to its side, rounded at its end.
    private var bar: some View {
        GeometryReader { proxy in
            let width = proxy.size.width, line = scale.line(in: width)
            Rectangle().fill(palette.line).frame(width: 1).offset(x: min(line, width - 1))
            if !month.partial {
                let length = scale.length(result.value, in: width), gain = result.value > 0
                UnevenRoundedRectangle(topLeadingRadius: gain ? 0 : 3, bottomLeadingRadius: gain ? 0 : 3,
                                       bottomTrailingRadius: gain ? 3 : 0, topTrailingRadius: gain ? 3 : 0)
                    .fill(gain ? palette.ink : palette.expense)
                    .frame(width: length, height: 6)
                    .offset(x: gain ? line : line - length, y: (proxy.size.height - 6) / 2)
            }
        }
        .accessibilityHidden(true)
    }
}
