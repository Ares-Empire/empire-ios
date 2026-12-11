import Foundation

nonisolated struct LedgerRevision: Equatable, Sendable {
    let ledger: UUID
    let revision: UInt64
}

nonisolated struct Dashboard: Codable {
    let version: Int
    let months: [Month]
    let categories: [Category]
    let incomeBuckets: [Category]
    var transactions: [Transaction]
    let overview: Overview
    let total: Totals
    let byMonth: [String: MonthData]
    let spend: [String: Series]
    let income: [String: Series]
    let pick: CategoryChoices
    /// Phone mode (brief 32; absent from the server's JSON): every cash movement, for the Cash page. A view, counted in
    /// no total.
    var cash: CashView? = nil

    var paybacksIgnored: [PaybackIgnored]? = nil
    var categoryChangedPaymentIds: [String]? = nil
    var suspendedPaybacks: [SuspendedPayback]? = nil
    var accounts: AccountsProjection? = nil

    var accountNames: [String: String] = [:]
    /// Phone mode: the accounts that have a typed balance, whatever the engine's rows count on (the Accounts page's pen,
    /// review of 426d #1). Not a wire field.
    var typedBalanceAccounts: Set<String> = []
    /// Phone mode: there is an import that brought payments, and every such import is left out (Numbers then offers
    /// Imports, brief 426d). Not a wire field.
    var everyImportLeftOut = false
    var ledgerRevision: LedgerRevision? = nil
    var reviewAccounts: [String: Set<String>]? = nil

    /// Built once with the dashboard, over all its months; an in-memory cache, not a wire field.
    var nameGroups: [String: PaymentNameGroup]? = nil

    // The server now sends its own nameGroups (row ids and server aggregates). The phone's expanded-row cache
    // is built by PaymentNames.apply and must never decode or encode under that API key.
    private enum CodingKeys: String, CodingKey {
        case version, months, categories, incomeBuckets, transactions, overview, total, byMonth, spend, income, pick
        case cash, paybacksIgnored, categoryChangedPaymentIds, suspendedPaybacks, accounts
    }

    static func decode(_ data: Data) throws -> Dashboard {
        let dashboard = try JSONDecoder().decode(Dashboard.self, from: data)
        guard dashboard.version == 2 else { throw DashboardError.unsupportedVersion }
        return dashboard
    }

    static func sample() throws -> Dashboard {
        guard let url = Bundle.main.url(forResource: "dashboard.sample", withExtension: "json") else {
            throw DashboardError.missingSample
        }
        return try decode(Data(contentsOf: url))
    }
}

nonisolated struct CategoryChoices: Codable {
    let spend: [String]
    let income: [String]
}

extension Dashboard {
    /// Static sample dashboards predate phone coverage. Their months are all eligible.
    nonisolated var barMonthKeys: [String] { overview.barMonthKeys ?? months.filter { !$0.isLeftOut }.map(\.key) }

    nonisolated var barMonths: [Month] {
        let eligible = Set(barMonthKeys)
        return months.filter { eligible.contains($0.key) && !$0.isLeftOut }
    }

    nonisolated var selectableMonths: [Month] {
        let eligible = Set(barMonthKeys)
        return months.filter { $0.isLeftOut ? hasLeftOutResult($0) : eligible.contains($0.key) }
    }

    nonisolated func hasLeftOutResult(_ month: Month) -> Bool {
        guard month.isLeftOut, let data = byMonth[month.key] else { return false }
        return data.income != 0 || data.expense != 0
    }

    nonisolated var effectivelyUncategorisedPayments: Set<String> {
        let changed = Set(categoryChangedPaymentIds ?? [])
        return Set(transactions.lazy.filter {
            changed.contains($0.id) && $0.receiptId == nil && $0.coveredBy == nil
                && $0.categoryName == CategoryName.uncategorised
        }.map(\.id))
    }

    func recategorisationChoices(amount: Double) -> [Category] {
        (Self.picksIncome(amount: amount) ? pick.income : pick.spend).compactMap { name in
            categories.first { $0.name == name }
        }
    }

    /// Money in moves among the income list (`pick.income`), everything else among spending (`pick.spend`).
    static func picksIncome(amount: Double) -> Bool { amount > 0 }


}

nonisolated struct Month: Codable, Identifiable {
    let key: String
    /// The server's English names ("Sep 2025", "Sep"); the app shows `title()` and `shortTitle()`.
    let label: String
    let short: String
    let year: Int
    let month: Int
    let days: Int
    let partial: Bool
    enum Coverage: String, Codable { case normal, leftOut }
    var coverage: Coverage? = nil
    var isLeftOut: Bool { coverage == .leftOut }
    var id: String { key }

    /// The month in the app's language: the server's "Sep 2025", or German "Sept. 2025".
    func title(_ language: AppLanguage = .current) -> String {
        german(language, style: { $0.month(.abbreviated).year() }) ?? label
    }

    /// The chart's axis label: "Sep", or German "Sept".
    func shortTitle(_ language: AppLanguage = .current) -> String {
        german(language, style: { $0.month(.abbreviated) }) ?? short
    }

    private func german(_ language: AppLanguage, style: (Date.FormatStyle) -> Date.FormatStyle) -> String? {
        guard language == .german, let date = WidgetFormatting.monthDate(key) else { return nil }
        let calendar = WidgetFormatting.calendar
        return date.formatted(style(Date.FormatStyle(date: .omitted, time: .omitted, locale: language.locale,
                                                     calendar: calendar, timeZone: calendar.timeZone)))
    }
}

nonisolated struct Category: Codable, Identifiable {
    enum Kind: String, Codable { case spend, income, transfer }
    let name: String
    let icon: String
    let color: String
    let kind: Kind
    var otherSide: Bool? = nil
    var id: String { name }
}

nonisolated struct Transaction: Codable, Identifiable {
    let id: String
    let date: String
    let day: Int
    let month: String
    let amount: Double
    let categoryName: String
    let tags: [String]
    var place: String
    let city: String
    let categoriesIn: [String]
    let incomeBuckets: [String]
    var counted: Double? = nil
    var paidBack: Double? = nil
    var paidBackBy: [PaymentLink]? = nil
    var paysBack: [PaymentLink]? = nil
    var countedAmount: Double { counted ?? amount }

    /// The receipts (brief 31; absent from the server's JSON): the receipt this row is (a cash receipt, or a
    /// card receipt not joined yet), a card receipt waiting for its bank payment, and on a withdrawal's "covered by
    /// receipts" row the receipts that took the cash.
    var receiptId: String? = nil
    var provisional: Bool? = nil
    var coveredBy: [String]? = nil
    /// Phone mode (brief 32): a cash withdrawal (the shop list's cash rule), a source of the wallet.
    var cashWithdrawal: Bool? = nil

    /// This payment's bank line when different from the shown name, and any own name's source.
    var bankName: String? = nil
    var isOwnName: Bool? = nil
    var ownNameSource: PaymentNameSource? = nil
    /// Opaque group identity; use as a dictionary key, never display it.
    var nameKey: String? = nil
    /// Phone mode only (brief 99): a bank payment's text as the bank wrote it (Verwendungszweck), for the quick sort's
    /// example lines. Nil for receipts, cash entries and server rows.
    var purpose: String? = nil
    /// Original import order, so a fixed-cost series keeps its anchor after an older file is imported.
    var ledgerSequence: Int? = nil
    /// The original merchant key (or exact bank line), independent of display names and shop grouping.
    var fixedCostKey: String? = nil
    /// Phone mode only (brief 387): the name of the account a bank payment is from, for the rows of "Not counted".
    var accountName: String? = nil
    /// Phone mode only (brief 435): money out to PayPal that the engine's PayPal rule makes an own transfer (its
    /// `paypalTopUps`), whose PayPal row is the counted purchase; a name's page says so under "Not counted". Nil otherwise.
    var paypalTopUp: Bool? = nil
    /// A payment in a currency other than the euro (aresium PR 6, brief 425): the engine's mark with the currency's code
    /// as the bank gave it ("CHF"; an unknown code is kept as it came; `CurrencyMark`). `amount` is then in that
    /// currency, and the payment counts on neither side, in no total. Missing or null: euros. Kept when the dashboard goes
    /// back to the engine (the fixed costs and the average leave such payments out).
    var uncountedCurrency: CurrencyMark? = nil

    /// A card receipt counted on its own until its bank payment comes.
    var isWaitingReceipt: Bool { provisional == true }
    /// Not in euros (`uncountedCurrency`, whatever its code): shown in its own currency, never added to a euro number.
    var isForeignCurrency: Bool { uncountedCurrency != nil }
}

/// The engine's `uncountedCurrency` on a payment not in euros (brief 425), read leniently so one odd value never fails the
/// whole dashboard: any text is kept as it came, and a value that is no text (the engine always writes text) still marks
/// the payment as not in euros, under the code "?", so it never lands in a euro total. Missing or null is no mark at all
/// (`Transaction`'s optional). Written back as its text: the engine leaves any payment with a mark out of the fixed costs
/// and the average.
nonisolated struct CurrencyMark: Codable, Equatable, Sendable {
    /// The code a value that is no text is shown under.
    static let unreadable = "?"

    /// The currency's code as the bank gave it ("CHF", or text that is no code, "Franken"), or `unreadable`.
    let code: String

    init(_ code: String) { self.code = code }

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        code = (try? value.decode(String.self)) ?? Self.unreadable
    }

    func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        try value.encode(code)
    }
}

/// The Cash page's data (the engine's `cash`, brief 32): each month's numbers and every cash movement from the
/// wallet's side. Card receipts, joined receipts and entries in another currency are not movements.
nonisolated struct CashView: Codable, Equatable {
    /// By `YYYY-MM`: only months with a movement.
    let months: [String: CashMonth]
    /// By date, oldest first (on one day, money in first).
    var movements: [CashMovement]
}

/// One month of cash, in positive euros. `unaccounted`: what the month's withdrawals still hold after everything that
/// took from them (the number their category shows): in the wallet still, or spent without a receipt.
nonisolated struct CashMonth: Codable, Equatable {
    let withdrawn: Double
    let received: Double
    let spent: Double
    let unaccounted: Double

    static let none = CashMonth(withdrawn: 0, received: 0, spent: 0, unaccounted: 0)
}

/// One movement of the wallet.
nonisolated struct CashMovement: Codable, Equatable, Identifiable {
    enum Kind: String, Codable, Equatable {
        /// Cash from the bank (a payment).
        case withdrawal
        /// Cash received, entered by hand.
        case received
        /// A cash receipt.
        case receipt
        /// Cash spent, entered by hand.
        case manual
    }
    /// The payment's id (a withdrawal) or the receipt's.
    let id: String
    let date: String
    /// From the wallet's side: + in, − out.
    let amount: Double
    let kind: Kind
    var otherSide: Bool? = nil
    var place: String
    /// The category's name on the dashboard ("Uncategorised" for none).
    let category: String
    /// Money out: the sources it took from ([]: all from elsewhere); nil for money in.
    let paidFrom: [String]?
    /// Money in: the movements out that took from it; nil for money out.
    let coveredBy: [String]?
    /// Money in: what it still holds; nil for money out.
    let left: Double?

    var isSource: Bool { kind == .withdrawal || kind == .received }
    var month: String { String(date.prefix(7)) }
}

nonisolated struct Overview: Codable {
    let expense: [Double]
    let income: [Double]
    let balance: [Double?]
    var barMonthKeys: [String]? = nil
}

nonisolated struct CategoryTotal: Codable, Identifiable {
    let name: String
    let total: Double
    var id: String { name }
}

nonisolated struct Totals: Codable {
    let expense: Double
    let income: Double
    let categories: [CategoryTotal]
    let incomeBuckets: [CategoryTotal]
}

nonisolated struct MonthData: Codable {
    let expense: Double
    let income: Double
    let categories: [CategoryTotal]
    let incomeBuckets: [CategoryTotal]
    let endBalance: Double?
    let dayExpense: [Double]
    let dayExpenseRunning: [Double]
    let dayIncome: [Double]
    let dayBalance: [Double?]

    var totals: Totals {
        Totals(expense: expense, income: income, categories: categories, incomeBuckets: incomeBuckets)
    }
}

nonisolated struct Series: Codable {
    let months: [Double]
    let days: [String: [Double]]
}

nonisolated enum DashboardError: LocalizedError {
    case unsupportedVersion, missingSample
    var errorDescription: String? {
        switch self {
        case .unsupportedVersion: String(localized: LocalizedStringResource("This dashboard version is not supported.",
                                                                            table: "AresiumShared",
                                                                            locale: .appLanguage))
        case .missingSample: String(localized: LocalizedStringResource("The bundled sample dashboard is missing.",
                                                                       table: "AresiumShared",
                                                                       locale: .appLanguage))
        }
    }
}

/// Where a bank payment's own name was saved .
nonisolated enum PaymentNameSource: String, Codable, Sendable { case shop, payment }

/// Separate positive money out and in, in euros.
nonisolated struct PaymentNameAmounts: Codable, Equatable, Sendable {
    var moneyOut: Double = 0
    var moneyIn: Double = 0
}

/// All payments of one name, over every dashboard month; rows newest first.
nonisolated struct PaymentNameGroup: Codable {
    /// The counted ones: the only payments in `amounts` and `months`.
    let rows: [Transaction]
    let amounts: PaymentNameAmounts
    /// Every dashboard month, including months without a payment of this name.
    let months: [String: PaymentNameAmounts]
    /// Search spellings: shown names, every bank line and own name, including hidden own names. Phone mode only.
    var names: [String]? = nil
    /// Its payments in Own transfers and Savings & investing (brief 387), newest first: found and listed with the name, in
    /// none of its totals. A name can have only these.
    var notCounted: [Transaction] = []
    /// The counted payments.
    var count: Int { rows.count }
    /// Every payment of the name, the counted ones first.
    var allRows: [Transaction] { rows + notCounted }
    var moneyOut: Double { amounts.moneyOut }
    var moneyIn: Double { amounts.moneyIn }
    /// What its payments that count nowhere came to, out and in; only shown as such, never added to `amounts`.
    var notCountedAmounts: PaymentNameAmounts {
        var out = 0, incoming = 0
        for row in notCounted {
            let cents = Int((abs(row.amount) * 100).rounded())
            if row.amount < 0 { out += cents } else { incoming += cents }
        }
        return PaymentNameAmounts(moneyOut: Double(out) / 100, moneyIn: Double(incoming) / 100)
    }
}

/// The engine's applied links (euros), distinct from the ledger's decimal-string storage.
nonisolated struct PaymentLink: Codable, Equatable, Sendable {
    let payment: String
    let amount: Double
}

nonisolated struct PaybackIgnored: Codable, Equatable, Sendable {
    let from: String
    let to: String
    let reason: String
    let amount: Double?
}
