import SwiftUI

// "Not counted" on screen (brief 387; the numbers and words are `Model/NotCounted.swift`): the section below a month's
// categories, and the same payments on a name's page.

/// The small heading over payments that count nowhere, in the small capitals of the app's other sections.
struct NotCountedHeading: View {
    let palette: Palette

    var body: some View {
        Text(verbatim: String(localized: "Not counted").uppercased())
            .font(AppFont.text(11, weight: .semibold)).tracking(1.3).foregroundStyle(palette.muted)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A month's "Not counted", at the end of its page on both sides: a hairline, the heading and a row for each of the two
/// categories with payments in that month, then one for the payments not in euros (brief 425); nothing at all without
/// any. It takes the month's rows, whatever page shows them.
struct NotCountedSection: View {
    let rows: [NotCountedRow]
    /// The month's payments not in euros; nil without any.
    let foreign: ForeignCurrencyRow?
    let palette: Palette
    let open: (NotCountedRow) -> Void
    let openForeign: () -> Void

    var body: some View {
        if !rows.isEmpty || foreign != nil {
            Rectangle().fill(palette.grid).frame(height: 1).padding(.horizontal, 12).padding(.vertical, 6)
            NotCountedHeading(palette: palette).padding(.top, 10).padding(.bottom, 2)
            ForEach(rows) { row in
                Button { open(row) } label: {
                    NotCountedRowLabel(icon: row.category.icon, color: row.category.color, title: row.category.shownName,
                                       caption: row.caption(), amounts: [Money.total(row.amount)], palette: palette)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("notCounted-\(row.meaning)")
            }
            if let foreign {
                let tile = ForeignCurrencyRow.tile()
                Button(action: openForeign) {
                    NotCountedRowLabel(icon: tile.icon, color: tile.color, title: tile.name,
                                       caption: ForeignCurrencyRow.caption(), amounts: foreign.sums.map { $0.text() },
                                       palette: palette)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("notCounted-foreignCurrency")
            }
        }
    }
}

/// A row of the section: the Cash row's look with the category's tile, what the number says under the name, and the
/// number in the second ink, since no total has it. The Foreign currency row has a number for each currency, one under
/// the other (brief 425: two on one line left the name too little room, and wrap badly at the largest text sizes).
private struct NotCountedRowLabel: View {
    let icon: String
    /// The category's colour as stored (its symbol's, `CategoryTile`).
    let color: String
    let title: String
    let caption: String
    let amounts: [String]
    let palette: Palette
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: 12) {
            CategoryTile(icon: icon, color: color, palette: palette).accessibilityHidden(true)
            RowColumns {
                VStack(alignment: .leading, spacing: 3) {
                    WholeWords(title).font(AppFont.text(14.5, weight: .semibold))
                    Text(verbatim: caption).font(AppFont.text(12.5)).foregroundStyle(palette.muted)
                }
                .fixedSize(horizontal: false, vertical: true)
            } amount: {
                // Below the words at the accessibility sizes (`RowColumns`), where they start at the left edge too.
                VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 3) {
                    ForEach(amounts, id: \.self) { amount in
                        Text(verbatim: amount).font(AppFont.amount(13.5)).foregroundStyle(palette.secondary).fixedSize()
                    }
                }
            }
            Image(systemName: "chevron.right").font(.system(size: 11, weight: .medium)).foregroundStyle(palette.muted)
                .accessibilityHidden(true)
        }
        .foregroundStyle(palette.ink).padding(.horizontal, 12).padding(.vertical, 11)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// A payment that counts nowhere on its name's page: the category's tile in the day's place and the day in the name's
/// (every row there has the page's name), then the category and the account, the amount signed and in ink.
struct NotCountedPaymentLabel: View {
    let payment: NotCountedPayment
    let palette: Palette

    var body: some View {
        HStack(spacing: 12) {
            CategoryTile(icon: payment.category.icon, color: payment.category.color, palette: palette).accessibilityHidden(true)
            RowColumns {
                VStack(alignment: .leading, spacing: 2) {
                    WholeWords(payment.day()).font(AppFont.text(14.5, weight: .semibold))
                    Text(verbatim: payment.line()).font(AppFont.text(12.5)).foregroundStyle(palette.muted)
                }
                .fixedSize(horizontal: false, vertical: true)
            } amount: {
                Text(verbatim: ForeignMoney.payment(payment.transaction.amount,
                                                    currency: payment.transaction.uncountedCurrency?.code))
                    .font(AppFont.amount(14)).fixedSize()
            }
        }
        .foregroundStyle(palette.ink).padding(.horizontal, 12).padding(.vertical, 11)
        .contentShape(Rectangle())
    }
}
