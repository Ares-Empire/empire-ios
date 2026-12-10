import SwiftUI

struct AccountsMonthScreen: View {
    let store: DashboardStore
    let month: String
    let palette: Palette

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let accounts = store.dashboard?.accounts, accounts.error == nil, let data = accounts.months[month] {
                    if store.dashboard?.months.first(where: { $0.key == month })?.isLeftOut != true {
                        RowColumns { Text("Result") } amount: { amount(data.resultCents) }
                    }
                    RowColumns { Text("Booked change") } amount: { amount(data.bookedChangeCents) }
                    ForEach(data.rows, id: \.accountId) { row in
                        RowColumns {
                            if let name = store.dashboard?.accountNames[row.accountId] {
                                Text(verbatim: name)
                            } else {
                                Text("Account")
                            }
                        } amount: {
                            if let cents = row.balanceCents { amount(cents) }
                            else { Text(verbatim: "—") }
                        }
                    }
                } else {
                    Text("Accounts unavailable")
                }
            }
            .foregroundStyle(palette.ink)
            .padding(18)
        }
    }

    private func amount(_ cents: Int) -> Text {
        Text(verbatim: Money.precise(Double(cents) / 100))
    }
}
