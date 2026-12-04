import SwiftUI

/// The quiet line under a month's total (brief 387): the other side's total and the month's result, in the second ink and
/// in the total's column. One line while it fits; otherwise the result takes a second line of its own, as Overview's
/// average line does. It says what the two totals make, so it opens nothing.
struct MonthResultLine: View {
    let result: MonthResult
    let side: DashboardSide
    let palette: Palette

    var body: some View {
        ViewThatFits(in: .horizontal) {
            Text(verbatim: result.oneLine(from: side)).lineLimit(1)
            VStack(alignment: .trailing, spacing: 2) {
                Text(verbatim: result.otherSide(from: side))
                Text(verbatim: result.result())
            }
            .multilineTextAlignment(.trailing)
        }
        .font(AppFont.text(12.5)).foregroundStyle(palette.secondary)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: result.oneLine(from: side)))
        .accessibilityIdentifier("monthResult")
    }
}
