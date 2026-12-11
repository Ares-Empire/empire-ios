import Foundation

// The shared engine's values as they cross the bridge (JSON), mirroring aresium/src/engine (index.ts and the files it
// exports). Field names are the engine's; optional fields the engine leaves out stay out when encoded, so a value passed
// back (a saved layout, say) reaches the engine exactly as it came.

// MARK: - categories (aresium/src/engine/categories.ts)

nonisolated struct EngineCategory: Codable, Equatable, Sendable {
    struct Names: Codable, Equatable, Sendable {
        let en: String
        let de: String
    }
    let id: String
    let name: Names
    /// The group in the picker ("Everyday", "Home", …): the engine's English word, worded by the app (`CategoryGroup`).
    let group: String
    /// "spend", "income" or "transfer": how it counts.
    let kind: String

    func name(in language: AppLanguage) -> String { language == .german ? name.de : name.en }
}

/// A category's icon (a Lucide name, mapped by `CategorySymbol`) and colour (`#RRGGBB`).
nonisolated struct CategoryLook: Codable, Equatable, Sendable {
    let icon: String
    let color: String
}

/// Everything the engine says about categories, read once per engine: the default list, the two built-ins, their looks
/// and the look of a person's own category.
nonisolated struct CategoryCatalog: Codable, Equatable, Sendable {
    let defaults: [EngineCategory]
    let builtIns: [EngineCategory]
    let looks: [String: CategoryLook]
    let custom: CategoryLook

    /// The built-in category for money between one's own accounts (`OWN_TRANSFERS`).
    static let ownTransfers = "own-transfers"
    /// The default category for money put aside: a fund purchase is no spending, so it is always there, ticked or not.
    static let savings = "savings-investing"
    /// The categories payments can always be in (brief 387). Both count as neither spending nor income, so neither is
    /// offered as an extra category.
    static let alwaysThere: Set<String> = [savings, ownTransfers]
    /// The built-in "Not sorted"; the app keeps such payments without a category (see `PhoneCategoryList`).
    static let notSorted = "not-sorted"

    func category(_ id: String) -> EngineCategory? {
        defaults.first { $0.id == id } ?? builtIns.first { $0.id == id }
    }

    /// Stored payback links use the catalog's transfer categories even when they are outside the picker's list.
    var transferIDs: Set<String> {
        Set((defaults + builtIns).map(\.id).filter { category($0)?.kind == "transfer" })
    }

    func look(_ id: String) -> CategoryLook { looks[id] ?? custom }
}

// MARK: - bank files (aresium/src/engine/readers/types.ts)

/// One payment as a reader read it. Dates are ISO strings (midnight UTC for a plain date), amounts decimal strings
/// ("-12.30"), exactly as the engine wrote them.
nonisolated struct BankTxn: Codable, Equatable, Sendable {
    let externalId: String
    let bookingDate: String
    var valueDate: String?
    let amount: String
    var balance: String?
    let currency: String
    let description: String
    var counterparty: String?
    /// The other party's IBAN (checked, no spaces, upper case), where the file has one: the own-transfer proof.
    var counterpartyIban: String?
    var raw: JSONValue?
    var balanceChecked: Bool? = nil

    /// The booking day, `YYYY-MM-DD`.
    var day: String { String(bookingDate.prefix(10)) }
}

nonisolated struct BankAccount: Codable, Equatable, Sendable {
    var iban: String?
    var name: String?
    var currency: String?
}

nonisolated struct BankName: Codable, Equatable, Sendable {
    let id: String
    let name: String
}

nonisolated struct StatementProblem: Codable, Equatable, Sendable {
    let reason: String
    let firstDay: String?
    let lastDay: String?
}

/// What `readBankFile` returns. An unknown CSV comes back without payments and with `needsLayout`: the person confirms
/// a layout, which is saved, and the file is read again with it.
nonisolated struct BankFile: Codable, Equatable, Sendable {
    /// "camt", "mt940", "paypal" or "csv".
    let format: String
    var bank: BankName?
    var account: BankAccount?
    let transactions: [BankTxn]
    var skipped: Int?
    var skippedBookedCount: Int?
    var statementProblems: [StatementProblem]?
    var layout: CsvLayout?
    var encoding: String?
    var needsLayout: LayoutGuess?

    /// The export a payment came from, as the sorting rules name it: PayPal's own export, or a bank's.
    var source: String { format == "paypal" ? "paypal" : "bank" }
}

/// A CSV table's layout (`CsvLayout` in types.ts): which column holds what. Columns count from 0 in the header row.
nonisolated struct CsvLayout: Codable, Equatable, Sendable {
    struct Columns: Codable, Equatable, Sendable {
        var date: Int
        var valueDate: Int?
        var amount: Int?
        var debit: Int?
        var credit: Int?
        var sign: Int?
        var counterparty: [Int]?
        var payer: Int?
        var payee: Int?
        var text: [Int]?
        var kind: Int?
        var iban: Int?
        var accountIban: Int?
        var balance: Int?
        var currency: Int?
        var reference: Int?
        var status: Int?
        var fees: [Int]?
        var addAmounts: [Int]?
    }

    struct LabelledText: Codable, Equatable, Sendable {
        let labels: [String]
        let counterparty: [String]
        let text: [String]
    }

    var version = 1
    var name: String?
    var profile: String?
    var separator: String
    var header: [String]
    var columnCount: Int?
    var dateFormat: String
    var numberFormat: String
    var columns: Columns
    var skipStatus: [String]?
    var keepStatus: [String]?
    var invertSign: Bool?
    var labelledText: LabelledText?
    var currency: String?
    /// The engine's id formula for a confirmed layout: "vrbank" keeps a VR Bank file's own payment ids when a
    /// spreadsheet only rewrote its dates or separator (aresium brief 85). Kept as saved; nil for every other layout.
    var idStyle: String?
}

/// What the layout guesser saw in one column (`ColumnInfo`).
nonisolated struct ColumnInfo: Codable, Equatable, Sendable {
    let index: Int
    let header: String
    /// "date", "amount", "iban", "sign", "currency", "text", "number" or "empty".
    let kind: String
    let samples: [String]
    var dateFormat: String?
}

/// An unknown CSV's guessed layout (`LayoutGuess`), for the person to confirm or change.
nonisolated struct LayoutGuess: Codable, Equatable, Sendable {
    var layout: CsvLayout?
    let confidence: Double
    let unsure: [String]
    let missing: [String]
    let separator: String
    let header: [String]
    let headerRow: Int
    let columns: [ColumnInfo]
    let preview: [BankTxn]
}

// MARK: - readings of an unknown file (aresium/src/engine/readers/readings.ts)

/// What a reading changes in the guessed layout (`ReadingReason`). `other` stands for a reason a newer engine might add,
/// so an unknown word never breaks the whole answer.
nonisolated enum ReadingReason: String, Codable, Equatable, Sendable, CaseIterable {
    /// Day and month the other way round (03/04 is 3 April or 4 March).
    case dateFormat
    /// Money out and money in the other way round (or read from two columns).
    case debitCredit
    /// Another amount column is the payment's amount.
    case amount
    /// A column of S/H, Soll/Haben, Lastschrift/Gutschrift marks says which way the money went.
    case sign
    /// Every amount the other way round (cards that list purchases as positive amounts).
    case invertSign
    /// The other party and the payment text the other way round.
    case counterpartyText
    /// Another text column is the other party.
    case counterparty
    /// The booking date and the value date the other way round.
    case valueDate
    case other

    init(from decoder: Decoder) throws {
        self = ReadingReason(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .other
    }
}

/// One way of reading an unknown CSV (`FileReading`): a complete layout, ready to save, and the first payments it reads
/// (at most 5). `reason` is nil for the engine's own guess, which comes first whenever it reads the file.
nonisolated struct FileReading: Codable, Equatable, Sendable {
    let reason: ReadingReason?
    let layout: CsvLayout
    let preview: [BankTxn]
}

/// `shareableLayout`'s answer: the layout as it may be sent (without `name` and `profile`), or why it may not
/// (`iban`, `email`, `date`, `amount`, `digits`, `tooLong`, `tooWide`, `tooLarge`, `unrecognisedHeader`, `invalid`).
nonisolated enum ShareCheck: Decodable, Equatable, Sendable {
    case shareable(CsvLayout)
    case notShareable(reason: String)

    private enum CodingKeys: String, CodingKey { case ok, layout, reason }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if try container.decode(Bool.self, forKey: .ok) {
            self = .shareable(try container.decode(CsvLayout.self, forKey: .layout))
        } else {
            self = .notShareable(reason: try container.decodeIfPresent(String.self, forKey: .reason) ?? "invalid")
        }
    }
}

// MARK: - sorting (aresium/src/engine/sorting)

/// A payment as the sorting rules see it (`TransferPayment` in sorting/transfers.ts): the text for the shop rules and
/// learned merchants; the account, its IBAN, the other party's IBAN, the signed amount and the date for the
/// own-transfer rules; the original row for PayPal's funding rows.
nonisolated struct SortingPayment: Codable, Equatable, Sendable {
    var counterparty: String?
    var description: String
    /// "bank" or "paypal".
    var source: String
    var account: String
    /// The account's own IBAN, when the file named it.
    var accountIban: String?
    var counterpartyIban: String?
    /// Negative = money out.
    var amount: Double
    var currency: String
    /// `YYYY-MM-DD`.
    var date: String
    var raw: JSONValue?
    /// The export's own id (PayPal's transaction code): links a PayPal purchase with its currency-conversion rows,
    /// which the own-transfer rules then leave out as the dashboard does.
    var externalId: String? = nil
    var id: String? = nil
    var paysBack: [PaymentLink]? = nil
}

/// One name job: the full payment/receipt inputs and the bank lines checked on their own.
nonisolated struct NameKeyInput: Encodable {
    let payments: [SortingPayment]
    let lines: [SortingPayment]
}

nonisolated struct NameKeys: Decodable {
    let keys: [String]
    let lineKeys: [String]
    /// The engine's cardMerchant(line) is non-null: the line describes a particular card payment.
    let cardLines: [Bool]
}

/// One payment's category from `sortPayments`, and the layer that chose it ("structural", "learned", "starter"), or
/// none.
nonisolated struct SortResult: Codable, Equatable, Sendable {
    let categoryId: String?
    let source: String?
}

// MARK: - the dashboard's input (aresium/src/engine/source.ts)

/// One stored payment for `buildDashboardSource` (`SourcePayment`).
nonisolated struct SourcePayment: Codable, Equatable, Sendable {
    let id: String
    let externalId: String
    /// Stable ledger account identity; never a display name or import sequence.
    var accountId: String? = nil
    /// Genuine bank order only. Existing imports do not store it, so phone mode omits it.
    var statementOrder: Int? = nil
    /// `YYYY-MM-DD`.
    let date: String
    let amount: Double
    let currency: String
    var balance: Double?
    let description: String
    var counterparty: String?
    var city: String?
    var raw: JSONValue?
    /// The category's name on the person's list, or nil while it has none ("Uncategorised" in the dashboard).
    var category: String?
    var tags: [String]
    var paysBack: [PaymentLink]? = nil
    var categorySource: CategorySource? = nil
}

/// A category on the person's list, with its look (`SourceCategory`).
nonisolated struct SourceCategory: Codable, Equatable, Sendable {
    let name: String
    let icon: String
    let color: String
    let excludeFromTotals: Bool
    var side: String? = nil
    var otherSide: Bool? = nil
    var id: String? = nil
}

nonisolated struct DashboardSourceInput: Codable, Equatable, Sendable {
    let transactions: [SourcePayment]
    let categories: [SourceCategory]
    /// Today, `YYYY-MM-DD`: the current month counts up to this day.
    let today: String
    /// The phone's receipts and cash entries (briefs 31, 32). Phone mode always sends them (possibly none), so the
    /// dashboard carries the Cash page's `cash` and marks the withdrawals; nil (left out of the JSON) is the server's
    /// dashboard as before.
    var receipts: [SourceReceipt]? = nil
    /// False: linked paybacks come off no total (brief 314). Nil (left out of the JSON) is the engine's default, true.
    var subtractPaybacks: Bool? = nil
    var phoneLedger: EnginePhoneLedger? = nil
}

nonisolated struct EngineImportSpan: Codable, Equatable, Sendable {
    let accountId: String
    let source: String
    let firstDay: String
    let lastDay: String
    let isIncluded: Bool
}

nonisolated struct EnginePhoneCoverage: Codable, Equatable, Sendable {
    let today: String
    let importSpans: [EngineImportSpan]
}

nonisolated struct EnginePhoneLedger: Codable, Equatable, Sendable {
    struct Account: Codable, Equatable, Sendable {
        let id: String
        let typedBalance: TypedBalance?
    }

    struct Observation: Codable, Hashable, Sendable {
        let accountId: String
        let paymentId: String
        let day: String
        let cents: Int
    }

    struct Break: Codable, Equatable, Sendable {
        enum Reason: String, Codable, Sendable { case leftOutBooking, deletedBooking, leftOutBalance, unreliableStatement }
        let accountId: String
        let firstDay: String
        let lastDay: String
        let reason: Reason
    }

    let importSpans: [EngineImportSpan]
    let excludedPaymentIds: [String]
    let transferContext: [SortingPayment]
    let accounts: [Account]
    let balanceObservations: [Observation]
    let balanceBreaks: [Break]
}


// MARK: - receipts (aresium/src/engine/receipts, brief 30)

/// Card or cash.
nonisolated enum ReceiptMethod: String, Codable, Equatable, Sendable, CaseIterable {
    case card, cash
}

/// `readReceipt`'s answer: what the engine made of Vision's text. A value not found is nil; `sure` says which came
/// from the register's code or a clear line (the check window asks the others first).
nonisolated struct ReceiptReading: Codable, Equatable, Sendable {
    struct Sure: Codable, Equatable, Sendable {
        var shop: Bool
        var date: Bool
        var total: Bool
        var method: Bool
    }
    var shop: String?
    /// The shop list's category id for the shop ("groceries"), when the list knows it.
    var categoryId: String?
    /// `YYYY-MM-DD` and `HH:MM`.
    var date: String?
    var time: String?
    var total: Double?
    /// ISO 4217; "EUR" when the receipt names none; nil only for an undecided "kr".
    var currency: String?
    var method: ReceiptMethod?
    var language: String?
    /// "code" (the register's QR code was read) or "text".
    var from: String
    /// The receipt's lines, top to bottom (look-alike letters made Latin): kept instead of a photo.
    var rows: [String]
    var sure: Sure

    /// Nothing read: the check window's empty fields (in euros, as the engine assumes when a receipt names none).
    static let nothing = ReceiptReading(currency: "EUR", from: "text", rows: [],
                                        sure: Sure(shop: false, date: false, total: false, method: false))
}

/// `matchReceipt`'s receipt: its day, total, currency and shop.
nonisolated struct MatchReceipt: Codable, Equatable, Sendable {
    let date: String
    let total: Double
    var currency: String?
    var shop: String?
}

/// `matchReceipt`'s payments: the stored ones (negative = money out).
nonisolated struct MatchPayment: Codable, Equatable, Sendable {
    let id: String
    let date: String
    let amount: Double
    var currency: String?
    var counterparty: String?
    var description: String?
}

/// A payment the person is asked about ("Is this the same payment?"), and why.
nonisolated struct ReceiptCandidate: Codable, Equatable, Sendable {
    enum Why: String, Codable, Equatable, Sendable {
        /// One of two or more payments with the receipt's exact amount.
        case severalSame
        /// The same shop with a bank amount larger by up to 200 (cash back, a tip) or smaller by less than 2 %.
        case amountDiffers
        /// The receipt is in another currency than the payment.
        case otherCurrency
    }
    let id: String
    let why: Why
    /// Days from the receipt to the booking (0–7).
    let days: Int
    /// Bank amount minus the receipt's total (positive: the bank took more); nil for another currency.
    let difference: Double?
}

/// `matchReceipt`'s answer: the one payment to join without asking, or the ones to ask about (best first, at most 5).
nonisolated struct ReceiptMatch: Codable, Equatable, Sendable {
    let exact: String?
    let candidates: [ReceiptCandidate]

    static let none = ReceiptMatch(exact: nil, candidates: [])
}

/// A stored receipt for `buildDashboardSource` (`SourceReceipt`): a cash receipt in another currency comes with its
/// euro amount as its total, in EUR.
nonisolated struct SourceReceipt: Codable, Equatable, Sendable {
    let id: String
    let date: String
    let total: Double
    let currency: String
    let method: ReceiptMethod
    /// The category's name on the person's list, or nil.
    var category: String?
    var shop: String?
    var paymentId: String?
    /// Brief 32: "out" (default) or "in" (cash received, entered by hand; cash only).
    var direction: ReceiptDirection? = nil
    /// "receipt" (default) or "manual": for the Cash page's words.
    var kind: ReceiptKind? = nil
    /// Cash out: the withdrawal's payment id or the received entry's id it was paid from; nil: automatic.
    var paidFrom: String? = nil
}
