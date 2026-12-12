import SwiftUI

/// The start screen of the layout Numbers (brief 390): one month as a big result with its income and expenses, then every
/// month with its result, which a tap shows above. Result and Accounts lead to the same month of account data.
struct NumbersScreen: View {
    let store: DashboardStore
    let palette: Palette
    /// Current, or as it opens (a card of the chooser).
    var scope = DashboardScope.current
    let band: AresiumBand
    var openGuide: (() -> Void)? = nil
    var openCategories: (() -> Void)? = nil
    /// Settings → Imports, while the iPhone has payments but none counts (brief 426d; nil: not offered).
    var openImports: (() -> Void)? = nil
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
                // The month's number and its two cards are one piece, the months another: the cards stand closer to the
                // number they make up than to the list below (brief 401).
                VStack(spacing: 0) {
                    monthNumber(month, result: result, lastPayment: months.lastPayment)
                        .padding(.horizontal, 18).padding(.top, Self.top)
                    SideCards(result: result, palette: palette) { pick(DashboardRoute(monthPage: month.key, side: $0)) }
                        .padding(.horizontal, 18).padding(.top, 28)
                    if store.dashboard?.accounts != nil {
                        // Brief 426d: today's total (or "—" and how many are known) and the month's change, between
                        // hairlines; a tap opens the Accounts page at this month.
                        if let page = store.accountsPage() {
                            if page.accounts.months[month.key] != nil {
                                Button { pick(.accounts(month: month.key)) } label: {
                                    AccountsRow(row: page.numbersRow(month.key), palette: palette)
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("accountsRow")
                                .padding(.horizontal, 18).padding(.top, 22)
                            }
                        } else {
                            Text("Accounts unavailable").font(AppFont.text(14)).foregroundStyle(palette.secondary)
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .padding(.horizontal, 18).padding(.top, 12)
                        }
                    }
                    // Every import left out while cash entries or receipts still give a month (review of 426d, #5): the way
                    // to Imports, as the empty message has it.
                    if store.everyImportLeftOut, let openImports {
                        ListCard(symbol: "tray.and.arrow.down", title: String(localized: "No bank payment counts"),
                                 line: String(localized: "Every import with bank payments is left out. Open Imports to take one back in."),
                                 palette: palette, open: openImports)
                            .accessibilityIdentifier("openImports")
                            .padding(.horizontal, 18).padding(.top, 18)
                    }
                    // Brief 215: while no category is chosen, the way to them.
                    if let openCategories, store.waitsForCategories {
                        CategoriesCard(palette: palette, open: openCategories).padding(.horizontal, 18).padding(.top, 18)
                    }
                    MonthsList(months: months, names: store.dashboard?.months ?? [], shown: month.key, palette: palette,
                               openOverview: { pick(.overview()) }, show: show)
                        .padding(.top, 38)
                }
            } else {
                EmptyMessage(text: store.emptyNumbersMessage, palette: palette)
                // Every import left out (brief 426d): the way to Imports, where one is taken back in, under the message.
                let leftOut = openImports != nil && store.everyImportLeftOut
                if leftOut, let openImports {
                    ImportsLink(tint: palette.secondary, action: openImports).padding(.top, -14)
                }
                if !months.isEmpty {
                    MonthsList(months: months, names: store.dashboard?.months ?? [], shown: "", palette: palette,
                               openOverview: { pick(.overview()) }, show: show)
                        .padding(.top, 24)
                }
                if !leftOut, let openGuide { GuideLink(tint: palette.secondary, action: openGuide).padding(.top, -14) }
            }
        }
    }

    @ViewBuilder private func monthNumber(_ month: Month, result: MonthResult, lastPayment: String?) -> some View {
        let number = MonthNumber(month: month, result: result, lastPayment: lastPayment, palette: palette)
        if let page = store.accountsPage(), page.accounts.months[month.key] != nil {
            Button { pick(.accounts(month: month.key)) } label: { number.contentShape(Rectangle()) }
                .buttonStyle(.plain)
        } else {
            number
        }
    }

    /// A month of the list: its numbers above, in place.
    private func show(_ month: String) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { store.showCurrent(month: month) }
        guard numbersAway else { return }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) { position.scrollTo(edge: .top) }
    }
}

/// "Open Imports" under Numbers' empty message, in the look of "How do I get my file?" (`GuideLink`).
private struct ImportsLink: View {
    let tint: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text("Open Imports").font(AppFont.text(13.5, weight: .semibold))
                Image(systemName: "arrow.right").font(.system(size: 11, weight: .semibold)).accessibilityHidden(true)
            }
            .foregroundStyle(tint)
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("openImports")
    }
}

// MARK: - the month in numbers

/// Numbers' way to the Accounts page (brief 426d, drafts 01 and 12): "Accounts" with the month's change beneath, today's
/// total with its day at the right (or "—" with how many are known), a chevron; between hairlines.
private struct AccountsRow: View {
    let row: AccountsPage.NumbersRow
    let palette: Palette
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: 10) {
            RowColumns {
                VStack(alignment: .leading, spacing: 3) {
                    WholeWords(String(localized: "Accounts")).font(AppFont.text(16, weight: .semibold))
                        .foregroundStyle(palette.ink)
                    if let change = row.change {
                        Text(verbatim: change).font(AppFont.text(13)).foregroundStyle(palette.secondary)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            } amount: {
                VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 2) {
                    Text(verbatim: row.total).font(AppFont.number(17, weight: .bold)).foregroundStyle(palette.ink).fixedSize()
                    if let caption = row.caption {
                        Text(verbatim: caption).font(AppFont.text(13)).foregroundStyle(palette.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(palette.muted)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 13)
        .overlay(alignment: .top) { Rectangle().fill(palette.line).frame(height: 1) }
        .overlay(alignment: .bottom) { Rectangle().fill(palette.line).frame(height: 1) }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: row.spoken))
    }
}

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
        // The big number's line keeps about a third of its size free above and below its figures: the month and the
        // caption move into that room, so the three read as one.
        VStack(spacing: 0) {
            CapsLabel(text: title, color: palette.secondary)
            BigNumber(text: Money.signedTotal(result.value))
                .foregroundStyle(month.partial ? palette.secondary : palette.ink)
                .padding(.top, -4)
            Text(verbatim: caption).font(AppFont.text(14.5, weight: .medium)).foregroundStyle(palette.secondary)
                .padding(.top, -8)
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

    /// The figures stand closer than the font sets them, the sign a little apart. The euro sign is smaller, so the
    /// figures carry the number: before them (English) at their top, as on a price, after them (German) on their line,
    /// close by, where the font's full space left a gap as wide as a figure.
    private func number(_ text: String, _ size: CGFloat) -> Text {
        let parts = AmountParts(text)
        let unit = (size * 0.58).rounded()
        func run(_ text: String, _ size: CGFloat, weight: Font.Weight = .bold, tracking: CGFloat = 0,
                 raised: CGFloat = 0) -> AttributedString {
            var piece = AttributedString(text)
            piece.font = AppFont.number(size, weight: weight)
            piece.tracking = tracking
            piece.baselineOffset = raised
            return piece
        }
        // The sign stands a little farther from what follows than the figures from each other (a small euro sign after
        // it needs more room than a figure). The font's minus is narrower than its plus in the same width, so it moves
        // closer by the difference, 0.08 of the size: "−315 €" read as "- 315 €".
        let signTracking = (parts.leading.isEmpty ? -size / 72 : size / 24) - (parts.sign == "−" ? size * 0.08 : 0)
        var line = run(parts.sign, size, tracking: signTracking)
        if !parts.leading.isEmpty {
            // JetBrains Mono's figures are 0.73 of its size high: raised by the difference, the euro's top meets theirs.
            line += run(parts.leading, unit, weight: .semibold, tracking: size / 40, raised: (size - unit) * 0.73)
        }
        line += run(parts.figures, size, tracking: -size / 24)
        if !parts.trailing.isEmpty {
            line += run(" ", size / 5)
            line += run(parts.trailing, unit, weight: .semibold)
        }
        return Text(line)
    }
}

/// An amount as the big number draws it: its sign, a currency before or after the figures, and the figures, so each can
/// have its own size. Spaces around the currency go; text without figures is all figures.
struct AmountParts: Equatable {
    var sign = "", leading = "", figures = "", trailing = ""

    init(_ text: String) {
        guard let first = text.firstIndex(where: \.isNumber), let last = text.lastIndex(where: \.isNumber) else {
            figures = text
            return
        }
        let head = text[..<first]
        sign = String(head.prefix { "+−-".contains($0) })
        leading = head.dropFirst(sign.count).trimmingCharacters(in: .whitespaces)
        figures = String(text[first...last])
        trailing = text[text.index(after: last)...].trimmingCharacters(in: .whitespaces)
    }

    init(sign: String = "", leading: String = "", figures: String, trailing: String = "") {
        (self.sign, self.leading, self.figures, self.trailing) = (sign, leading, figures, trailing)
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
        let shape = RoundedRectangle(cornerRadius: Ink.cardRadius, style: .continuous)
        Button(action: open) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    // The calmer look (the owner, 2026-12-12): the name in the second ink, the amount in ink, as the three
                    // numbers' names.
                    Text(verbatim: side.title).font(AppFont.text(14, weight: .semibold))
                        .foregroundStyle(palette.secondary)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(palette.muted)
                }
                ZStack(alignment: .leading) {
                    ForEach(amounts, id: \.self) { number($0).lineLimit(1).hidden() }
                    number(amount)
                }
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            }
            .padding(EdgeInsets(top: 16, leading: 16, bottom: 17, trailing: 15))
            .frame(maxWidth: .infinity, alignment: .leading)
            .background { RaisedCard(shape: shape, palette: palette) }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: [side.title, amount].joined(separator: ", ")))
        .accessibilityIdentifier("card-" + side.rawValue)
    }

    private func number(_ text: String) -> some View {
        WholeWords(text).font(AppFont.number(25, weight: .bold)).tracking(-0.4).foregroundStyle(palette.ink)
    }
}

/// The cards' surface, as the Empire's glass is lit (`GlassCard`) but drawn with shapes alone, as it lies on the start
/// screen the chooser shrinks: a little light from the top and an edge bright at the top left that fades along it. On
/// the light wall the card stands out on a soft shadow, its shape's own (no pass).
struct RaisedCard: View {
    let shape: RoundedRectangle
    let palette: Palette

    var body: some View {
        shape.fill(palette.raisedCard.shadow(.drop(color: palette.cardShadow, radius: 13, y: 10)))
            .overlay {
                shape.fill(LinearGradient(colors: [palette.raisedSheen, .clear], startPoint: .top, endPoint: .bottom))
            }
            .overlay {
                shape.strokeBorder(LinearGradient(colors: [palette.raisedEdge, palette.raisedEdgeShade],
                                                  startPoint: .topLeading, endPoint: .bottomTrailing))
            }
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
                                    amounts: months.years.flatMap(\.rows).filter(\.canSelect).map { Money.signedTotal($0.result.value) },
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
                            ResultRow(month: month, row: row, scale: months.scale, columns: columns,
                                      picked: row.month == shown, palette: palette) { show(row.month) }
                                .disabled(!row.canSelect)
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
    let row: ResultMonths.Row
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
        .accessibilityLabel(Text(verbatim: row.canSelect ? ResultWording.spoken(month, result: row.result) : CurrentMonthWording.other(month)))
        .accessibilityHint(row.canSelect ? Text("Shows its numbers above.") : Text(""))
        .accessibilityAddTraits(picked ? .isSelected : [])
        .accessibilityIdentifier("month-" + month.key)
    }

    private var name: some View {
        Text(verbatim: CurrentMonthWording.other(month)).font(AppFont.text(14.5, weight: .semibold))
            .foregroundStyle(month.partial ? palette.secondary : palette.ink)
    }

    @ViewBuilder private var amount: some View {
        if row.canSelect {
            Text(verbatim: Money.signedTotal(row.result.value)).font(AppFont.number(13.5))
                .foregroundStyle(month.partial ? palette.secondary : palette.ink).lineLimit(1).fixedSize()
        }
    }

    /// The line runs through the rows; the bar goes from it to its side, rounded at its end.
    private var bar: some View {
        GeometryReader { proxy in
            let width = proxy.size.width, line = scale.line(in: width)
            Rectangle().fill(palette.line).frame(width: 1).offset(x: min(line, width - 1))
            if !month.partial && !month.isLeftOut {
                let length = scale.length(row.result.value, in: width), gain = row.result.value > 0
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
