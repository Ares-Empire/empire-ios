import Foundation

/// Settings → Export: everything Aresium keeps on this iPhone, as one JSON file the person keeps themselves
/// (`Aresium-<date>.json`, through the share sheet). Restoring reads it back into an empty store, checked first, all or
/// nothing. Schema version 2 (brief 31) adds the receipts; version 3 (brief 33) the receipts' direction, kind, where
/// cash was paid from and the shop as read, and the corrected shop names; version 4 adds payment names and name rules.
/// Version 5 adds category sides and otherSide; version 6 allows personal names on defaults. Version 7 adds payback links; version 8 adds fixed-cost exclusions. Version 9 adds the single category source. Version 10: payments, extra
/// categories and receipts may be in Savings & investing without an entry for it. Version 11 adds import history,
/// including each payment's memberships, key provenance, bank-given balances and open
/// checks. A change to
/// these fields (or to `LedgerPayment`, `LedgerAccount`, `ChosenCategory`, `LearnedRule`, `CsvLayout`, `LedgerReceipt`,
/// `ShopNameCorrection`, `PaymentNameRule`, `FixedCostMark`) is a new version, and `restore` keeps reading the older ones.
nonisolated struct LedgerExport: Codable, Equatable, Sendable {
    static let currentSchema = 12
    /// The versions `decode` reads.
    static let readableSchemas = 1...currentSchema
    static let appName = "Aresium"
    static let openBreakStart = "1900-01-01"

    var app = Self.appName
    var schema = Self.currentSchema
    /// The day it was made, `YYYY-MM-DD`.
    var exported: String
    var accounts: [LedgerAccount]
    var payments: [LedgerPayment]
    var categories: [ChosenCategory]
    var learned: [LearnedRule]
    var layouts: [CsvLayout]
    /// Schema 2: the receipts (none in a version 1 file).
    var receipts: [LedgerReceipt] = []
    /// Schema 3: the shop names the person corrected (none in older files).
    var shopNames: [ShopNameCorrection] = []

    /// Schema 4: names for bank merchants.
    var nameRules: [PaymentNameRule] = []
    /// Schema 8: the series taken out of fixed costs / regular income.
    var fixedCostMarks: [FixedCostMark] = []
    /// Schema 11: the files and earlier imports the payments belong to.
    var imports: [LedgerImport] = []
    var deletionGaps: [DeletionGap] = []

    init(schema: Int = Self.currentSchema, exported: String, accounts: [LedgerAccount], payments: [LedgerPayment], categories: [ChosenCategory],
         learned: [LearnedRule], layouts: [CsvLayout], receipts: [LedgerReceipt] = [],
         shopNames: [ShopNameCorrection] = [], nameRules: [PaymentNameRule] = [], fixedCostMarks: [FixedCostMark] = [],
         imports: [LedgerImport] = [], deletionGaps: [DeletionGap] = []) {
        self.schema = schema
        self.exported = exported
        self.accounts = accounts
        self.payments = payments
        self.categories = categories
        self.learned = learned
        self.layouts = layouts
        self.receipts = receipts
        self.shopNames = shopNames
        self.nameRules = nameRules
        self.fixedCostMarks = fixedCostMarks
        self.imports = imports
        self.deletionGaps = deletionGaps
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        app = try container.decode(String.self, forKey: .app)
        schema = try container.decode(Int.self, forKey: .schema)
        exported = try container.decode(String.self, forKey: .exported)
        accounts = try container.decode([LedgerAccount].self, forKey: .accounts)
        payments = try container.decode([LedgerPayment].self, forKey: .payments)
        categories = try container.decode([ChosenCategory].self, forKey: .categories)
        learned = try container.decode([LearnedRule].self, forKey: .learned)
        layouts = try container.decode([CsvLayout].self, forKey: .layouts)
        receipts = try container.decodeIfPresent([LedgerReceipt].self, forKey: .receipts) ?? []
        shopNames = try container.decodeIfPresent([ShopNameCorrection].self, forKey: .shopNames) ?? []
        nameRules = try container.decodeIfPresent([PaymentNameRule].self, forKey: .nameRules) ?? []
        fixedCostMarks = try container.decodeIfPresent([FixedCostMark].self, forKey: .fixedCostMarks) ?? []
        if schema >= 12 {
            imports = try container.decode([LedgerImport].self, forKey: .imports)
        } else {
            let legacy = schema == 11
                ? try container.decode([LegacyImport].self, forKey: .imports)
                : try container.decodeIfPresent([LegacyImport].self, forKey: .imports) ?? []
            imports = legacy.map(\.value)
        }
        deletionGaps = try container.decodeIfPresent([DeletionGap].self, forKey: .deletionGaps) ?? []
    }

    private struct LegacyImport: Decodable {
        let id: UUID
        let account: String
        let fileName: String?
        let importedAt: Date
        let earlier: Bool
        let newCount: Int
        let alreadyCount: Int
        let markedCount: Int

        var value: LedgerImport {
            LedgerImport(id: id, account: account, fileName: fileName, importedAt: importedAt, earlier: earlier,
                         newCount: newCount, alreadyCount: alreadyCount, markedCount: markedCount)
        }
    }

    /// The file's name: `Aresium-2026-10-27.json`.
    var fileName: String { "Aresium-\(exported).json" }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var value = encoder.singleValueContainer()
            if encoder.codingPath.last?.stringValue == "importedAt" {
                // Keep subsecond order for files selected together, at the exact precision of Date.
                try value.encode(date.timeIntervalSinceReferenceDate)
            } else {
                try value.encode(date.ISO8601Format())
            }
        }
        return try encoder.encode(self)
    }

    /// Reads an export; anything that is not one is `invalidExport`, one with a schema above `currentSchema` (whose
    /// fields this version may not know) `newerExport`.
    static func decode(_ data: Data) throws -> LedgerExport {
        let export: LedgerExport
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let value = try decoder.singleValueContainer()
            if decoder.codingPath.last?.stringValue == "importedAt" {
                return Date(timeIntervalSinceReferenceDate: try value.decode(Double.self))
            }
            return try Date.ISO8601FormatStyle().parse(value.decode(String.self))
        }
        do { export = try decoder.decode(LedgerExport.self, from: data) }
        catch {
            if let start = try? decoder.decode(Start.self, from: data), start.isNewer { throw LedgerError.newerExport }
            throw LedgerError.invalidExport("not an export: \(error)")
        }
        if Start(app: export.app, schema: export.schema).isNewer { throw LedgerError.newerExport }
        guard export.app == appName else { throw LedgerError.invalidExport("app \(export.app)") }
        guard readableSchemas.contains(export.schema) else { throw LedgerError.invalidExport("schema \(export.schema)") }
        guard export.schema >= 2 || export.receipts.isEmpty else { throw LedgerError.invalidExport("receipts in schema 1") }
        guard export.schema >= 3 || (export.shopNames.isEmpty && !export.receipts.contains(where: \.usesSchema3))
        else { throw LedgerError.invalidExport("schema 3 fields in schema \(export.schema)") }
        guard export.schema >= 4 || (export.nameRules.isEmpty && !export.payments.contains { $0.ownName != nil })
        else { throw LedgerError.invalidExport("schema 4 fields in schema \(export.schema)") }
        guard export.schema >= 7 || !export.payments.contains(where: { !($0.paysBack ?? []).isEmpty })
        else { throw LedgerError.invalidExport("paybacks before schema 7") }
        guard export.schema >= 8 || export.fixedCostMarks.isEmpty else { throw LedgerError.invalidExport("fixed costs before schema 8") }
        try export.validateCategorySources()
        try export.validateImports()
        return export
    }

    /// What says which file it is, readable whatever else a newer version writes.
    private struct Start: Decodable {
        let app: String
        let schema: Int
        var isNewer: Bool { app == LedgerExport.appName && schema > LedgerExport.currentSchema }
    }

    private func validateCategorySources() throws {
        guard schema >= 9 || (!payments.contains { $0.categorySource == .single }
            && !receipts.contains { $0.categorySource == .single })
        else { throw LedgerError.invalidExport("single category source before schema 9") }
    }

    /// Store days use the local time zone and the Gregorian calendar.
    static func day(_ date: Date, calendar: Calendar = .current) -> String {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let parts = gregorian.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 1970, parts.month ?? 1, parts.day ?? 1)
    }

    /// Checks that the export holds together before anything is written: ids and payment keys unique, every payment on
    /// one of its accounts, dates and amounts readable, categories known (a default or built-in one, or one's own on
    /// its list), sources known.
    func validate(catalog: CategoryCatalog) throws {
        try validateCategorySources()
        try validateImports()
        func fail(_ reason: String) -> LedgerError { .invalidExport(reason) }
        let accountIDs = Set(accounts.map(\.id))
        guard accountIDs.count == accounts.count else { throw fail("duplicate account") }
        let chosenIDs = Set(categories.map(\.id))
        guard chosenIDs.count == categories.count else { throw fail("duplicate category") }
        let known = Set(catalog.defaults.map(\.id))
        for category in categories {
            if ChosenCategory.isCustom(category.id) {
                guard let name = category.name, !name.trimmingCharacters(in: .whitespaces).isEmpty else {
                    throw fail("custom category without a name")
                }
            } else if !known.contains(category.id) {
                throw fail("unknown category \(category.id)")
            }
        }
        let list = PhoneCategoryList(catalog: catalog, chosen: categories)
        for category in categories {
            if let name = category.name {
                guard schema >= 6 || ChosenCategory.isCustom(category.id) else { throw fail("default name before schema 6") }
                if schema >= 6 {
                    guard (try? list.checkedName(name, excluding: category.id)) == name else { throw fail("category name") }
                }
            }
        }
        for category in categories where schema >= 5 {
            if ChosenCategory.isCustom(category.id) {
                guard category.side.flatMap(CategorySide.init(rawValue:)) != nil else { throw fail("category side") }
            } else {
                guard category.side == nil else { throw fail("default category side") }
            }
            guard catalog.category(category.id)?.kind != "transfer" || !category.otherSide
            else { throw fail("transfer other side") }
        }
        // Payments may be in a chosen category or one that is always there (Savings & investing needs no entry); learned
        // rules may also point at a default category that is not ticked now (they wait for it).
        let paymentCategories = chosenIDs.union(CategoryCatalog.alwaysThere)
        // Own transfers is never an extra category.
        let listedIDs = Set(list.listedIDs)
        let ruleCategories = paymentCategories.union(known)
        var ids = Set<String>(), keys = Set<String>()
        for payment in payments {
            guard ids.insert(payment.id).inserted, keys.insert(payment.key).inserted else { throw fail("duplicate payment") }
            guard accountIDs.contains(payment.account) else { throw fail("payment without its account") }
            guard ["bank", "paypal"].contains(payment.source), !payment.externalId.isEmpty else { throw fail("payment source") }
            guard Self.isDay(payment.bookingDate), payment.valueDate.map(Self.isDay) ?? true else { throw fail("payment date") }
            guard Self.isAmount(payment.amount), payment.balance.map(Self.isAmount) ?? true else { throw fail("payment amount") }
            if let category = payment.category {
                guard paymentCategories.contains(category) else { throw fail("payment category \(category)") }
            }
            guard payment.extraCategories.allSatisfy(listedIDs.contains) else { throw fail("payment extra category") }
            guard (payment.category == nil) == (payment.categorySource == .none) else { throw fail("category source") }
        }
        guard schema >= 4 || (nameRules.isEmpty && !payments.contains { $0.ownName != nil })
        else { throw fail("names before schema 4") }
        for payment in payments {
            if let name = payment.ownName {
                guard PaymentNames.normalized(name) == name, !name.isEmpty else { throw fail("payment name") }
            }
        }
        var nameMerchants = Set<String>()
        for rule in nameRules {
            guard !rule.merchant.isEmpty, nameMerchants.insert(rule.merchant).inserted,
                  !rule.name.isEmpty, PaymentNames.normalized(rule.name) == rule.name
            else { throw fail("payment name rule") }
        }
        guard schema >= 8 || fixedCostMarks.isEmpty else { throw fail("fixed costs before schema 8") }
        var markIDs = Set<String>()
        for mark in fixedCostMarks {
            guard mark.key.hasPrefix("bank:") || ["merchant:", "own:"].contains(where: { mark.key.hasPrefix($0) && mark.key.count > $0.count }),
                  !mark.anchor.isEmpty, ids.contains(mark.anchor), markIDs.insert(mark.id).inserted
            else { throw fail("fixed cost mark") }
        }
        try Paybacks.validateStored(payments: payments, transferIDs: catalog.transferIDs)
        var merchants = Set<String>()
        for rule in learned {
            guard !rule.merchant.isEmpty, merchants.insert(rule.merchant).inserted, ruleCategories.contains(rule.category)
            else { throw fail("learned rule") }
        }
        var receiptIDs = Set<String>(), joined = Set<String>()
        // Cash can be paid from a withdrawal (a payment) or from cash received (an entry, possibly later in the file).
        let cashSources = ids.union(receipts.filter { $0.direction == .in }.map(\.id))
        for receipt in receipts {
            guard receiptIDs.insert(receipt.id).inserted else { throw fail("duplicate receipt") }
            guard Self.isDay(receipt.date) else { throw fail("receipt date") }
            guard Self.isAmount(receipt.total), receipt.totalValue > 0, receipt.euroAmount.map(Self.isAmount) ?? true
            else { throw fail("receipt amount") }
            guard receipt.currency.count == 3, receipt.currency.allSatisfy({ $0.isASCII && $0.isUppercase })
            else { throw fail("receipt currency") }
            if let category = receipt.category {
                guard paymentCategories.contains(category) else { throw fail("receipt category \(category)") }
            }
            guard (receipt.category == nil) == (receipt.categorySource == .none) else { throw fail("receipt category source") }
            if let payment = receipt.paymentID {
                guard receipt.method == .card, receipt.direction == .out, ids.contains(payment),
                      joined.insert(payment).inserted
                else { throw fail("receipt payment") }
            }
            // Money received is cash entered by hand; only cash going out is paid from somewhere.
            guard receipt.direction == .out || (receipt.method == .cash && receipt.paidFrom == nil)
            else { throw fail("receipt direction") }
            if let source = receipt.paidFrom {
                guard receipt.method == .cash, source != receipt.id, cashSources.contains(source)
                else { throw fail("receipt paid from") }
            }
        }
        var corrected = Set<String>()
        for correction in shopNames {
            guard !correction.read.isEmpty, ShopNames.key(correction.read) == correction.read,
                  !correction.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  corrected.insert(correction.read).inserted
            else { throw fail("shop name") }
        }
    }

    func validateImports() throws {
        if schema < 12 {
            guard deletionGaps.isEmpty, accounts.allSatisfy({ $0.typedBalance == nil }),
                  payments.allSatisfy({ $0.balanceEvidence == nil })
            else { throw LedgerError.invalidExport("balance evidence before schema 12") }
        }
        for account in accounts { try account.typedBalance?.validate() }
        for gap in deletionGaps {
            guard !gap.account.isEmpty, !gap.currency.isEmpty, Self.isDay(gap.firstDay),
                  Self.isDay(gap.lastDay), gap.firstDay <= gap.lastDay
            else { throw LedgerError.invalidExport("deletion gap") }
        }
        if schema < 11 {
            guard imports.isEmpty, payments.allSatisfy({
                ($0.importIDs ?? []).isEmpty && ($0.keyImports ?? [:]).isEmpty && ($0.checkAgainst ?? []).isEmpty
                    && $0.bankBalance == nil && $0.primaryKey == nil
            }) else { throw LedgerError.invalidExport("import history before schema 11") }
            return
        }
        let accountIDs = Set(accounts.map(\.id))
        var byImport: [UUID: LedgerImport] = [:]
        var earlierAccounts = Set<String>()
        for record in imports {
            guard byImport.updateValue(record, forKey: record.id) == nil,
                  accountIDs.contains(record.account), record.newCount >= 0, record.alreadyCount >= 0,
                  record.markedCount >= 0, record.markedCount <= record.newCount,
                  record.earlier ? (record.fileName == nil && earlierAccounts.insert(record.account).inserted)
                                 : (record.fileName?.isEmpty == false)
            else { throw LedgerError.invalidExport("import record") }
            if let count = record.skippedBookedCount, count < 0 {
                throw LedgerError.invalidExport("skipped booking count")
            }
            if record.balanceBreakFirstDay != nil || record.balanceBreakLastDay != nil {
                guard let first = record.balanceBreakFirstDay, let last = record.balanceBreakLastDay,
                      Self.isDay(first), Self.isDay(last), first <= last
                else { throw LedgerError.invalidExport("statement balance break") }
            }
        }
        let byPayment = Dictionary(payments.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var keys = Set<String>()
        for payment in payments {
            guard let keyImports = payment.keyImports, keyImports[payment.key] != nil
            else { throw LedgerError.invalidExport("payment primary key provenance") }
            if let balance = payment.bankBalance, !Self.isAmount(balance) || balance != payment.balance {
                throw LedgerError.invalidExport("payment bank balance")
            }
            let prefix = LedgerPayment.key(account: payment.account, source: payment.source, externalId: "")
            var union = Set<UUID>()
            for (key, imports) in keyImports {
                guard key.hasPrefix(prefix), key.count > prefix.count, keys.insert(key).inserted
                else { throw LedgerError.invalidExport("payment key") }
                guard !imports.isEmpty,
                      imports.allSatisfy({ byImport[$0]?.account == payment.account && union.insert($0).inserted })
                else { throw LedgerError.invalidExport("payment key provenance") }
            }
            guard let memberships = payment.importIDs, memberships.count == union.count, Set(memberships) == union
            else { throw LedgerError.invalidExport("payment import membership") }
            for evidence in payment.balanceEvidence ?? [] {
                let suppliers = Set(evidence.suppliers)
                guard !suppliers.isEmpty, suppliers.count == evidence.suppliers.count, suppliers.isSubset(of: union),
                      payment.source == "bank", (-9_007_199_254_740_991...9_007_199_254_740_991).contains(evidence.cents)
                else { throw LedgerError.invalidExport("balance provenance") }
            }
            let candidates = payment.checkAgainst ?? []
            guard !candidates.isEmpty else { continue }
            guard payment.source == "bank", Set(candidates).count == candidates.count,
                  let group = BankBookingGroup(day: payment.bookingDate, amount: payment.amount, currency: payment.currency)
            else { throw LedgerError.invalidExport("payment check") }
            for id in candidates {
                guard let candidate = byPayment[id], candidate.id != payment.id, candidate.source == "bank",
                      candidate.account == payment.account,
                      BankBookingGroup(day: candidate.bookingDate, amount: candidate.amount, currency: candidate.currency) == group
                else { throw LedgerError.invalidExport("payment check candidate") }
            }
        }
    }

    /// `YYYY-MM-DD`, a real calendar day.
    static func isDay(_ value: String) -> Bool {
        let parts = value.split(separator: "-", omittingEmptySubsequences: false)
        guard value.count == 10, value.utf8.allSatisfy({ $0 == 45 || (48...57).contains($0) }), parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let year = Int(parts[0]), year > 0, let month = Int(parts[1]), let day = Int(parts[2]),
              (1...12).contains(month), day >= 1 else { return false }
        let leap = year.isMultiple(of: 4) && (!year.isMultiple(of: 100) || year.isMultiple(of: 400))
        let days = [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        return day <= days[month - 1]
    }

    /// A plain decimal string as the engine writes them: "-12.30", "1080.00".
    static func isAmount(_ value: String) -> Bool {
        value.wholeMatch(of: /-?\d+(\.\d+)?/) != nil
    }
}
