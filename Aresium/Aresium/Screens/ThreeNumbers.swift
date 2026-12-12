import SwiftUI

/// The head of a pair of pages in the layouts without a graph (brief 390): the month, then Income, Expenses and Result
/// beside each other. A tap on Income or Expenses shows its page below, as a swipe does where the pages swipe.
struct ThreeNumbersHead: View {
    let store: DashboardStore
    let palette: Palette
    let scope: DashboardScope
    @Binding var side: DashboardSide
    /// Where the pager under it stands (nil when only one page is laid out in a layout preview).
    let turn: PageTurn?
    /// The head in view: where it scrolls with the lists, each page has one.
    let shown: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // A month's page has its month in the header above.
            if scope.isCurrent || scope == .overview {
                RangeLine(store: store, palette: palette, scope: scope, picksMonth: true)
            }
            ThreeNumbers(result: store.result(scope), side: $side, turn: turn, palette: palette)
                .tourAnchor(shown ? .sides : nil)
        }
        .padding(.horizontal, 18).padding(.top, 16)
    }
}

/// Income, expenses and what they make, from one result: two to choose from, with a line under the one shown, and a number.
/// In columns while they fit, the amounts a little smaller before they become rows. The calmer look (the owner,
/// 2026-12-12): the amounts in ink; "Income" and "Expenses" in their colours, as on Numbers' cards (v3: the same word in
/// the same colour on every screen; the line under the side shown and a soft light behind its sum say which is shown,
/// `SumLight`); the result's name in the second ink.
struct ThreeNumbers: View {
    /// nil while nothing is loaded.
    let result: MonthResult?
    @Binding var side: DashboardSide
    let turn: PageTurn?
    let palette: Palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let sides = DashboardLayout.Head.threeNumbers.sides

    var body: some View {
        ViewThatFits(in: .horizontal) {
            columns(amount: 20)
            columns(amount: 17)
            rows
        }
        .background(alignment: .bottom) { Rectangle().fill(palette.line).frame(height: 1) }
        .backgroundPreferenceValue(SumSpans.self) { spans in
            GeometryReader { proxy in
                SumLight(sums: Self.sides.compactMap { spans[$0].map { proxy[$0] } }, side: side, turn: turn, palette: palette)
            }
        }
        .overlayPreferenceValue(SideSpans.self) { spans in
            GeometryReader { proxy in
                TurnLine(spans: Self.sides.compactMap { spans[$0].map { proxy[$0] } }, side: side, turn: turn, palette: palette)
            }
        }
        .accessibilityElement(children: .contain)
    }

    // MARK: columns

    private func columns(amount size: CGFloat) -> some View {
        ThreeColumns(spacing: 14) {
            ForEach(Self.sides, id: \.self) { side in
                choice(side) {
                    number(side.title, sideInk(side), amount(side), palette.ink, size: size, sum: side)
                        .padding(.bottom, 9)
                }
            }
            number(resultTitle, palette.secondary, resultAmount, resultInk, size: size)
                .padding(.bottom, 9).padding(.leading, 14)
                .overlay(alignment: .leading) { Rectangle().fill(palette.line).frame(width: 1) }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: spokenResult))
                .accessibilityIdentifier("threeResult")
        }
    }

    /// `sum`: the side whose sum this is, for the light behind it; nil for the result.
    private func number(_ title: String, _ titleColor: Color, _ amount: String, _ ink: Color, size: CGFloat,
                        sum: DashboardSide? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: title).font(AppFont.text(12.5, weight: .semibold)).foregroundStyle(titleColor)
            Text(verbatim: amount).font(AppFont.amount(size, weight: .bold)).tracking(-0.3).foregroundStyle(ink)
                .sumSpan(sum)
        }
        .lineLimit(1).fixedSize()
    }

    // MARK: rows

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(Self.sides, id: \.self) { side in
                choice(side) { row(side.title, sideInk(side), amount(side), palette.ink, sum: side) }
            }
            row(resultTitle, palette.secondary, resultAmount, resultInk)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: spokenResult))
                .accessibilityIdentifier("threeResult")
        }
    }

    /// The name and its amount on one line while they fit, otherwise the amount below it at the right edge.
    private func row(_ title: String, _ titleColor: Color, _ amount: String, _ ink: Color,
                     sum: DashboardSide? = nil) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(verbatim: title).font(AppFont.text(14.5, weight: .semibold)).foregroundStyle(titleColor)
                Spacer(minLength: 0)
                Text(verbatim: amount).font(AppFont.amount(18, weight: .bold)).foregroundStyle(ink).sumSpan(sum)
            }
            .lineLimit(1)
            VStack(alignment: .leading, spacing: 0) {
                WholeWords(title).font(AppFont.text(14.5, weight: .semibold)).foregroundStyle(titleColor)
                WholeWords(amount).font(AppFont.amount(18, weight: .bold)).foregroundStyle(ink)
                    .sumSpan(sum)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .padding(.vertical, 8).frame(minHeight: 44)
    }

    // MARK: pieces

    private func choice(_ side: DashboardSide, @ViewBuilder label: () -> some View) -> some View {
        Button { withAnimation(reduceMotion ? nil : .default) { self.side = side } } label: {
            label().frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .anchorPreference(key: SideSpans.self, value: .bounds) { [side: $0] }
        .accessibilityLabel(Text(verbatim: [side.title, amount(side)].joined(separator: ", ")))
        .accessibilityAddTraits(side == self.side ? .isSelected : [])
        .accessibilityIdentifier("three-" + side.rawValue)
    }

    private func sideInk(_ side: DashboardSide) -> Color { palette.sideName(income: side == .income) }

    private func amount(_ side: DashboardSide) -> String {
        result.map { Money.total(side == .income ? $0.income : $0.expense) } ?? " "
    }

    private var running: Bool { result?.soFar == true }
    private var resultTitle: String { ResultWording.caption(running: running, lastPayment: nil) }
    private var resultAmount: String { result.map { Money.signedTotal($0.value) } ?? " " }
    private var resultInk: Color { running ? palette.secondary : palette.ink }
    private var spokenResult: String { [resultTitle, ResultWording.spoken(result?.value ?? 0)].joined(separator: ", ") }
}

/// Where a pager stands between its two pages, 0 to 1. Only the line under the three numbers reads it, so a swipe draws
/// nothing else again.
@MainActor @Observable
final class PageTurn {
    /// nil: the line stands under the side shown, and moves with it (the pushed pages but while a finger drags them).
    var position: CGFloat?

    /// Read from a page in view; nil for one a page's width away.
    nonisolated static func position(of page: DashboardSide, in sides: [DashboardSide], proxy: GeometryProxy) -> CGFloat? {
        let frame = proxy.frame(in: .named(GraphMotion.pages))
        guard frame.width > 0, frame.minX.magnitude < frame.width, let index = sides.firstIndex(of: page) else { return nil }
        return CGFloat(index) - frame.minX / frame.width
    }
}

/// The line under the side shown, in its colour: it goes along with the pages, finger or tap.
private struct TurnLine: View {
    /// The two choices' places, in the sides' order.
    let spans: [CGRect]
    let side: DashboardSide
    let turn: PageTurn?
    let palette: Palette
    private static let height: CGFloat = 2.5

    var body: some View {
        if spans.count == 2 {
            let place = turn?.position ?? CGFloat(ThreeNumbers.sides.firstIndex(of: side) ?? 0)
            let part = min(max(place, 0), 1)
            let between = { (edge: KeyPath<CGRect, CGFloat>) in
                spans[0][keyPath: edge] + (spans[1][keyPath: edge] - spans[0][keyPath: edge]) * part
            }
            Rectangle().fill(palette.incomeText)
                .overlay { Rectangle().fill(palette.expenseText).opacity(part) }
                .frame(width: between(\.width), height: Self.height)
                .offset(x: between(\.minX), y: between(\.maxY) - Self.height)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

/// The soft light behind the sum of the side shown, in its colour (the owner, 2026-12-12): an elliptical gradient on a
/// rectangle around the amount, fading to nothing before the line under it, never a shadow or a blur (a pathless shadow
/// behind a changing number came out as a black box on the owner's iPhone, `CLAUDE.md` → The look). It goes over from
/// one sum to the other as the line does, with the pages, so it fades rather than moves (also with Reduce Motion).
/// Only it reads the pages' place, as the line does, so a swipe draws nothing else again.
private struct SumLight: View {
    /// The two sums' places, in the sides' order.
    let sums: [CGRect]
    let side: DashboardSide
    let turn: PageTurn?
    let palette: Palette

    var body: some View {
        if sums.count == 2 {
            let place = turn?.position ?? CGFloat(ThreeNumbers.sides.firstIndex(of: side) ?? 0)
            let part = min(max(place, 0), 1)
            ZStack(alignment: .topLeading) {
                light(around: sums[0], color: palette.incomeLight).opacity(1 - part)
                light(around: sums[1], color: palette.expenseLight).opacity(part)
            }
            .allowsHitTesting(false).accessibilityHidden(true)
        }
    }

    /// Wider than the amount and a little higher, its middle on the amount's.
    private func light(around sum: CGRect, color: Color) -> some View {
        let size = CGSize(width: sum.width + 56, height: sum.height + 22)
        return Rectangle()
            .fill(EllipticalGradient(stops: [.init(color: color, location: 0), .init(color: color.opacity(0.55), location: 0.4),
                                            .init(color: color.opacity(0), location: 1)],
                                     center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5))
            .frame(width: size.width, height: size.height)
            .offset(x: sum.midX - size.width / 2, y: sum.midY - size.height / 2)
    }
}

/// Where each side's sum stands, for its light.
private struct SumSpans: PreferenceKey {
    static let defaultValue: [DashboardSide: Anchor<CGRect>] = [:]
    static func reduce(value: inout [DashboardSide: Anchor<CGRect>], nextValue: () -> [DashboardSide: Anchor<CGRect>]) {
        value.merge(nextValue()) { $1 }
    }
}

private extension View {
    /// A side's sum, for `SumLight`; nil (the result) has none.
    @ViewBuilder func sumSpan(_ side: DashboardSide?) -> some View {
        if let side { anchorPreference(key: SumSpans.self, value: .bounds) { [side: $0] } } else { self }
    }
}

private struct SideSpans: PreferenceKey {
    static let defaultValue: [DashboardSide: Anchor<CGRect>] = [:]
    static func reduce(value: inout [DashboardSide: Anchor<CGRect>], nextValue: () -> [DashboardSide: Anchor<CGRect>]) {
        value.merge(nextValue()) { $1 }
    }
}

/// Three columns over the width: equal shares, the last a tenth more for its sign, and where an amount needs more than its
/// share the others make room.
struct ThreeColumns: Layout {
    let spacing: CGFloat

    static func widths(needs: [CGFloat], room: CGFloat) -> [CGFloat] {
        let weights = needs.indices.map { $0 == needs.count - 1 ? CGFloat(1.1) : 1 }
        var fixed = Set<Int>()
        while true {
            let left = room - fixed.reduce(0) { $0 + needs[$1] }
            let weight = needs.indices.filter { !fixed.contains($0) }.reduce(0) { $0 + weights[$1] }
            let share = { (index: Int) in weight > 0 ? left * weights[index] / weight : 0 }
            let short = needs.indices.filter { !fixed.contains($0) && needs[$0] > share($0) + 0.01 }
            if short.isEmpty { return needs.indices.map { fixed.contains($0) ? needs[$0] : share($0) } }
            fixed.formUnion(short)
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let needs = subviews.map { $0.sizeThatFits(.unspecified) }
        let least = needs.reduce(0) { $0 + $1.width } + spacing * CGFloat(max(0, needs.count - 1))
        return CGSize(width: max(least, proposal.width.map { $0.isFinite ? $0 : least } ?? least),
                      height: needs.map(\.height).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let needs = subviews.map { $0.sizeThatFits(.unspecified).width }
        let widths = Self.widths(needs: needs, room: bounds.width - spacing * CGFloat(max(0, needs.count - 1)))
        var x = bounds.minX
        for (subview, width) in zip(subviews, widths) {
            subview.place(at: CGPoint(x: x, y: bounds.minY), proposal: ProposedViewSize(width: width, height: bounds.height))
            x += width + spacing
        }
    }
}
