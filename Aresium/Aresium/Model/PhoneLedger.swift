import Foundation
import SwiftData

/// Who set a payment's category.
nonisolated enum CategorySource: String, Codable, Sendable, CaseIterable {
    /// The engine's structural rules: own transfers (PayPal's bank lines, pairs between two accounts).
    case structural
    /// A merchant the person sorted before (a Switch, `learn`).
    case learned
    /// The shop rules shipped with the engine.
    case starter
    /// The person, by hand (Switch, Add, or answering where an unticked category's payments go).
    case manual
    /// A hand-set category that does not teach a merchant rule.
    case single
    /// The receipt joined to it (brief 31): a payment not sorted takes its receipt's category.
    case receipt
    /// Nothing yet: not sorted.
    case none

    static func movedSource(_ previous: String, target: String?) -> Self {
        guard target != nil else { return .none }
        return previous == single.rawValue ? .single : .manual
    }

    /// A category the person gave (by hand, or through the receipt they checked): sorting and the "also the others"
    /// answer never change it.
    static func keeps(_ source: String) -> Bool { source == manual.rawValue || source == single.rawValue || source == receipt.rawValue }
}

nonisolated struct LedgerAccount: Codable, Equatable, Sendable {
    let id: String
    var name: String
    var iban: String?
    var bank: String?
    var currency: String?
    var typedBalance: TypedBalance? = nil
}

/// A stored payment as a value (also its shape in an export, schema version 1).
nonisolated struct LedgerPayment: Codable, Equatable, Sendable {
    let id: String
    let account: String
    let source: String
    let externalId: String
    let bookingDate: String
    var valueDate: String?
    let amount: String
    let currency: String
    let text: String
    var counterparty: String?
    var counterpartyIban: String?
    var balance: String?
    var raw: JSONValue?
    var category: String?
    var categorySource: CategorySource
    var extraCategories: [String]
    var sequence: Int
    /// Schema 4 export: this payment alone, before any shop rule. Never used for sorting.
    var ownName: String? = nil
    /// Schema 7: links carried by money in, with decimal euros as stored money.
    var paysBack: [LedgerPayback]? = nil
    /// Schema 11: the union of key provenance, included in the export and checked on restore.
    var importIDs: [UUID]? = nil
    var checkAgainst: [String]? = nil
    /// Each active key, including the primary key, with the imports that supplied it.
    var keyImports: [String: [UUID]]? = nil
    /// A surviving key can take over when the original key expires. The bank's external ID stays as read.
    var primaryKey: String? = nil
    /// A balance after booking supplied by a file, kept apart from calculated balances.
    var bankBalance: String? = nil
    var balanceEvidence: [ImportBalanceEvidence]? = nil
    /// What makes a payment unique: the same booking imported again (from the same export or an overlapping one) has
    /// the same key.
    static func key(account: String, source: String, externalId: String) -> String {
        [account, source, externalId].joined(separator: "\u{1F}")
    }

    var key: String { primaryKey ?? Self.key(account: account, source: source, externalId: externalId) }

    static func importIDs(in keyImports: [String: [UUID]], primaryKey: String) -> [UUID] {
        let keys = [primaryKey] + keyImports.keys.filter { $0 != primaryKey }.sorted()
        var seen = Set<UUID>()
        return keys.flatMap { keyImports[$0, default: []] }.filter { seen.insert($0).inserted }
    }
    var amountValue: Double { Double(amount) ?? 0 }
    /// Where it was spent or who paid: the counterparty, else the text (as the dashboard's `place`).
    var place: String { counterparty.flatMap { $0.isEmpty ? nil : $0 } ?? text }

    var sourcePaybacks: [PaymentLink]? {
        paysBack?.map { PaymentLink(payment: $0.payment, amount: Double($0.amount) ?? 0) }
    }

    /// The payment as the sorting rules see it. `accountIban`: its account's IBAN; `raw`: false for the merchant key
    /// alone, which reads only the texts.
    func sorting(accountIban: String? = nil, raw: Bool = true) -> SortingPayment {
        SortingPayment(counterparty: counterparty, description: text, source: source, account: account,
                       accountIban: accountIban, counterpartyIban: counterpartyIban, amount: amountValue,
                       currency: currency, date: bookingDate, raw: raw ? self.raw : nil, externalId: externalId)
    }
}

/// A category on the person's list: a default one (by id), or their own (`custom-…`, with its name and look).
nonisolated struct ChosenCategory: Codable, Equatable, Sendable {
    let id: String
    /// The personal name: required for own categories, optional override for defaults.
    var name: String?
    var order: Int
    /// Only for one's own categories: the icon and colour chosen when it was made (`OwnCategoryLook`, brief 36), kept so
    /// it never changes. An export carries it; one without it (made before) gets a look when restored.
    var look: CategoryLook? = nil

    /// Own categories only: "spend" or "income". Defaults use the catalog.
    var side: String? = nil
    /// Also offered for the opposite payment direction; totals still follow the home side.
    var otherSide: Bool = false

    /// Friends is offered for money in too as it is ticked: friends are paid and pay back.
    static func startsWithOtherSide(_ id: String) -> Bool { id == "friends" }

    private enum CodingKeys: String, CodingKey { case id, name, order, look, side, otherSide }

    init(id: String, name: String? = nil, order: Int, look: CategoryLook? = nil,
         side: String? = nil, otherSide: Bool = false) {
        self.id = id
        self.name = name
        self.order = order
        self.look = look
        self.side = side
        self.otherSide = otherSide
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        name = try values.decodeIfPresent(String.self, forKey: .name)
        order = try values.decode(Int.self, forKey: .order)
        look = try values.decodeIfPresent(CategoryLook.self, forKey: .look)
        side = try values.decodeIfPresent(String.self, forKey: .side)
        otherSide = try values.decodeIfPresent(Bool.self, forKey: .otherSide) ?? false
    }

    static func isCustom(_ id: String) -> Bool { id.hasPrefix("custom-") }

    /// How many of the stored entries the person ticked. Savings & investing is always there (`PhoneCategoryList`), so an
    /// entry of it (from before, or made by renaming it) is no choice: with nothing else, none is chosen yet.
    static func ticked(_ chosen: [ChosenCategory]) -> Int { chosen.count { $0.id != CategoryCatalog.savings } }
}

nonisolated struct LearnedRule: Codable, Equatable, Sendable {
    let merchant: String
    let category: String
}

/// What the phone store holds, in numbers, for the screens (the first screen, Settings).
nonisolated struct LedgerSummary: Equatable, Sendable {
    var payments = 0
    var unsorted = 0
    var accounts = 0
    var learned = 0
    var layouts = 0
    var receipts = 0
    var nameRules = 0
    var fixedCostMarks = 0
    var imports = 0
    var paymentsToCheck = 0
    var chosen: [ChosenCategory] = []
    /// How many categories the person ticked (`ChosenCategory.ticked`).
    var tickedCategories: Int { ChosenCategory.ticked(chosen) }

    /// Nothing imported, kept or learned yet (chosen categories may exist): an export can be restored into it.
    var isEmpty: Bool { payments == 0 && accounts == 0 && learned == 0 && layouts == 0 && receipts == 0 && nameRules == 0 && fixedCostMarks == 0 && imports == 0 }
}

/// The payments added from one file.
nonisolated struct AddedPayments: Equatable, Sendable {
    var newIDs: [String] = []
    /// Already in the store (the same booking from an earlier import, or twice in this one).
    var already = 0
    var accountName: String
    var added = 0
    var marked = 0
    var skippedBookedCount = 0
}

/// All payments in the order the sorting rules get them, with what else sorting needs.
nonisolated struct SortingSnapshot: Sendable {
    let token: LedgerRevision
    let ids: [String]
    let payments: [SortingPayment]
    let chosen: [String]
    let phoneCoverage: EnginePhoneCoverage
    let learned: [String: String]
}

nonisolated enum LedgerError: LocalizedError, Equatable {
    case ended
    case notFound
    case notEmpty
    case invalidExport(String)
    case unreadableBackupBalances(Int)
    /// An export of a newer version: its schema is above the ones this one reads.
    case newerExport
    case nameTaken
    case emptyName
    case receiptNotFound
    case importDeleted
    case importsSharePayment
    case importMatchConflict([ImportBookingEvidence.Field])

    var errorDescription: String? {
        switch self {
        case .ended: nil
        case .notFound: String(localized: "This payment is no longer on this iPhone.")
        case .notEmpty: String(localized: "An export can only be restored while Aresium has no data on this iPhone.")
        case .invalidExport: String(localized: "This file is not an Aresium export, or it is damaged. Nothing was restored.")
        case .unreadableBackupBalances(let count):
            String(localized: "Backup blocked. Balance data could not be read for \(count) entries. See Imports.")
        case .newerExport: String(localized: "This export was made with a newer version of Aresium. Update Aresium, then restore it. Nothing was restored.")
        case .nameTaken: String(localized: "There is already a category with this name.")
        case .emptyName: String(localized: "Type a name for the category.")
        case .receiptNotFound: String(localized: "This receipt is no longer on this iPhone.")
        case .importDeleted: String(localized: "This import has been deleted.")
        case .importsSharePayment: String(localized: "One import contains both payments as separate rows.")
        case .importMatchConflict(let fields): ImportPresentation.conflict(fields)
        }
    }
}

extension Error {
    var ledgerFailureMessage: String? {
        guard self as? LedgerError != .ended else { return nil }
        return localizedDescription
    }
}

/// The storage work: the person's accounts and payments, chosen categories, learned rules and saved layouts,
/// export and restore. Values in, values out; the models never leave the actor. The engine is not used here
/// (`PhoneBackend` brings the two together).
actor PhoneLedger: ModelActor {
    /// Created on the ledger executor when batch work first needs a save revision.
    var batchSaveObserver: BatchSaveObserver?
    var importAdmissionRevision: UInt64 = 0
    var cachedDashboard: PhoneDashboardCache?
    var transferCategoryIDs = CategoryCatalog.alwaysThere
    nonisolated let modelContainer: ModelContainer
    private nonisolated let executor: PhoneLedgerExecutor
    nonisolated var modelExecutor: any ModelExecutor { executor }
    nonisolated var unownedExecutor: UnownedSerialExecutor { executor.asUnownedSerialExecutor() }

    init(modelContainer: ModelContainer) {
        self.modelContainer = modelContainer
        executor = PhoneLedgerExecutor(container: modelContainer)
    }

    private var ended = false

    func end() {
        ended = true
        modelContext.rollback()
        cachedDashboard = nil
    }

    #if DEBUG
    private var failNextSave = false
    func failNextSaveForTesting() { failNextSave = true }
    #endif

    /// The actor serializes this check with end(), including work that suspended to call the engine.
    func saveChanges() throws {
        guard !ended else {
            modelContext.rollback()
            throw LedgerError.ended
        }
        #if DEBUG
        if failNextSave {
            failNextSave = false
            throw CocoaError(.fileWriteUnknown)
        }
        #endif
        if let batchSaveObserver {
            try batchSaveObserver.saving { try modelContext.save() }
        } else {
            try modelContext.save()
        }
    }

    // An old context may still point to the path of a replacement store. Refuse reads as well so
    // SwiftData cannot turn a stopped operation into a disk error displayed by its caller.
    func fetch<T: PersistentModel>(_ request: FetchDescriptor<T>) throws -> [T] {
        guard !ended else { throw LedgerError.ended }
        return try modelContext.fetch(request)
    }

    private func fetchCount<T: PersistentModel>(_ request: FetchDescriptor<T>) throws -> Int {
        guard !ended else { throw LedgerError.ended }
        return try modelContext.fetchCount(request)
    }

    // MARK: summary

    func summary() throws -> LedgerSummary {
        try PickerTiming.measure("ledger.summary") {
            LedgerSummary(payments: try fetchCount(FetchDescriptor<StoredPayment>()),
                          unsorted: try fetchCount(FetchDescriptor<StoredPayment>(predicate: #Predicate { $0.category == nil })),
                          accounts: try fetchCount(FetchDescriptor<StoredAccount>()),
                          learned: try fetchCount(FetchDescriptor<StoredRule>()),
                          layouts: try fetchCount(FetchDescriptor<StoredLayout>()),
                          receipts: try fetchCount(FetchDescriptor<StoredReceipt>()),
                          nameRules: try fetchCount(FetchDescriptor<StoredPaymentName>()),
                          fixedCostMarks: try fetchCount(FetchDescriptor<StoredFixedCostExclusion>()),
                          imports: try fetchCount(FetchDescriptor<StoredImport>()),
                          paymentsToCheck: try fetch(FetchDescriptor<StoredPayment>()).count { !$0.checkAgainst.isEmpty },
                          chosen: try chosen())
        }
    }

    // MARK: categories

    func chosen() throws -> [ChosenCategory] {
        try fetch(FetchDescriptor<StoredChosen>(sortBy: [SortDescriptor(\.order), SortDescriptor(\.id)]))
            .map { ChosenCategory(id: $0.id, name: $0.customName, order: $0.order, look: Self.look(of: $0),
                                  side: $0.side, otherSide: $0.otherSide) }
    }

    /// Ticks a default category (or adds one's own, with `name`, and gives it its look beside the other own ones,
    /// `OwnCategoryLook`). Ticking one that is on the list changes nothing.
    func choose(_ id: String, name: String? = nil, side: String? = nil) throws {
        try PickerTiming.measure("ledger.choose") {
            let all = try fetch(FetchDescriptor<StoredChosen>())
            guard !all.contains(where: { $0.id == id }) else { return }
            insertChosen(id, name: name, side: side, after: all)
            try saveChanges()
        }
    }

    /// The new entry at the list's end, for an action that saves by itself.
    func insertChosen(_ id: String, name: String? = nil, side: String? = nil, after all: [StoredChosen]) {
        var look: CategoryLook?
        if ChosenCategory.isCustom(id) {
            let others = all.filter { ChosenCategory.isCustom($0.id) }.compactMap(Self.look)
            look = OwnCategoryLook.look(for: name ?? "", besides: others)
        }
        modelContext.insert(StoredChosen(id: id, customName: name, order: (all.map(\.order).max() ?? -1) + 1, look: look,
                                         side: ChosenCategory.isCustom(id) ? (side ?? "spend") : nil,
                                         otherSide: ChosenCategory.startsWithOtherSide(id)))
    }

    /// One's own categories without a look (made before brief 36, or restored from an older export) get theirs, in the
    /// order they were made, as if added one after the other (`OwnCategoryLook.fill`), and the caller saves the context. Run
    /// when the store is opened (`PhoneStorage.open`) and in a restore; nothing happens when every one has its look.
    nonisolated static func giveOwnCategoriesLooks(in context: ModelContext) throws {
        let own = try context.fetch(FetchDescriptor<StoredChosen>(sortBy: [SortDescriptor(\.order), SortDescriptor(\.id)]))
            .filter { ChosenCategory.isCustom($0.id) }
        guard own.contains(where: { look(of: $0) == nil }) else { return }
        let looks = OwnCategoryLook.fill(own.map { (name: $0.customName ?? "", look: look(of: $0)) })
        for (category, look) in zip(own, looks) where Self.look(of: category) == nil {
            category.icon = look.icon
            category.color = look.color
        }
    }

    /// Once per old chosen category, before the store is exposed or after an older export's payments are restored.
    /// The engine computes the old net from primary categories exactly as it did before explicit sides.
    nonisolated static func giveCategoriesSides(in context: ModelContext) throws {
        let all = try context.fetch(FetchDescriptor<StoredChosen>())
        let pending = all.filter { !$0.sidesAssigned }
        guard !pending.isEmpty else { return }
        let payments = try context.fetch(FetchDescriptor<StoredPayment>()).map(Self.value)
        let receipts = try context.fetch(FetchDescriptor<StoredReceipt>()).map(Self.value)
        var list: PhoneCategoryList?
        let kinds = try AresiumEngine.legacyCategoryKinds { catalog in
            let old = PhoneCategoryList(catalog: catalog, chosen: all.map {
                ChosenCategory(id: $0.id, name: $0.customName, order: $0.order)
            }, language: .english)
            list = old
            let input = PhoneDashboard.input(payments: payments, list: old, today: LedgerExport.day(.now), receipts: receipts)
            // Classification is all-time. The date only selects the current dashboard month.
            let categories = input.categories.map {
                SourceCategory(name: $0.name, icon: $0.icon, color: $0.color, excludeFromTotals: $0.excludeFromTotals)
            }
            return DashboardSourceInput(transactions: input.transactions, categories: categories,
                                        today: input.today, receipts: input.receipts)
        }
        guard let list else { return }
        for category in pending {
            let wasIncome = list.name(of: category.id).flatMap { kinds[$0] } == "income"
            if ChosenCategory.isCustom(category.id), category.side == nil {
                category.side = wasIncome ? "income" : "spend"
            } else if list.side(of: category.id) == .spend, wasIncome {
                category.otherSide = true
            }
            category.sidesAssigned = true
        }
    }

    /// Returns which directions have primary payments, including receipts/entries as the engine receives them.
    func hasPayments(in id: String, direction: ReceiptDirection) throws -> Bool {
        let payments = try allStoredPayments()
        if payments.contains(where: { $0.category == id && ($0.amountValue > 0 ? .in : ReceiptDirection.out) == direction }) {
            return true
        }
        let paymentIDs = Set(payments.map(\.id))
        return try receipts().contains { receipt in
            guard receipt.category == id,
                  receipt.kind == .manual || receipt.paymentID.map({ !paymentIDs.contains($0) }) ?? true,
                  receipt.euros != nil else { return false }
            return (receipt.method == .card ? ReceiptDirection.out : receipt.direction) == direction
        }
    }

    func setSide(_ side: CategorySide, of id: String) throws {
        guard ChosenCategory.isCustom(id),
              let category = try fetch(FetchDescriptor<StoredChosen>(predicate: #Predicate { $0.id == id })).first
        else { throw LedgerError.notFound }
        if let old = category.side.flatMap(CategorySide.init(rawValue:)), old != side,
           try hasPayments(in: id, direction: old.direction) {
            category.otherSide = true
        }
        category.side = side.rawValue
        category.sidesAssigned = true
        try saveChanges()
    }

    func setOtherSide(_ on: Bool, for id: String, saving: Bool = true) throws {
        guard let category = try fetch(FetchDescriptor<StoredChosen>(predicate: #Predicate { $0.id == id })).first
        else { throw LedgerError.notFound }
        category.otherSide = on
        category.sidesAssigned = true
        if saving { try saveChanges() }
    }

    /// Only the name changes; every reference, look and choice stays on the stable id. Savings & investing is always
    /// there, usually without an entry: its name makes one, at the end of the list, where it stood without.
    func rename(_ id: String, to name: String?) throws {
        let all = try fetch(FetchDescriptor<StoredChosen>())
        if let category = all.first(where: { $0.id == id }) {
            category.customName = name
        } else {
            guard id == CategoryCatalog.savings, let name else { throw LedgerError.notFound }
            modelContext.insert(StoredChosen(id: id, customName: name, order: (all.map(\.order).max() ?? -1) + 1))
        }
        try saveChanges()
    }

    /// A stored category's own look: both parts, or none.
    private nonisolated static func look(of category: StoredChosen) -> CategoryLook? {
        guard let icon = category.icon, let color = category.color else { return nil }
        return CategoryLook(icon: icon, color: color)
    }

    /// How many payments are in a category (as their category; extra "Add" categories not counted).
    func paymentCount(in category: String) throws -> Int {
        try fetchCount(FetchDescriptor<StoredPayment>(predicate: #Predicate { $0.category == category }))
    }

    /// `paymentCount(in:)` for every category that has payments, by id.
    func paymentCounts() throws -> [String: Int] {
        try PickerTiming.measure("ledger.paymentCounts") {
            var counts: [String: Int] = [:]
            for payment in try countedPayments().rows {
                if let category = payment.category { counts[category, default: 0] += 1 }
            }
            return counts
        }
    }

    /// Unticks a category. Its payments move to `target` (set by hand) or, with nil, to Not sorted; it is taken off
    /// every payment's extra categories. Learned rules into one's own category go with it; rules into a default one
    /// stay (the engine ignores them while it is not on the list, and they work again when it is ticked again).
    func unchoose(_ id: String, moveTo target: String?) throws {
        try PickerTiming.measure("ledger.unchoose") {
            for payment in try fetch(FetchDescriptor<StoredPayment>(predicate: #Predicate { $0.category == id })) {
                payment.category = target
                payment.categorySource = CategorySource.movedSource(payment.categorySource, target: target).rawValue
                payment.extraCategories.removeAll { $0 == id || $0 == target }
            }
            for payment in try fetch(FetchDescriptor<StoredPayment>()) where payment.extraCategories.contains(id) {
                payment.extraCategories.removeAll { $0 == id }
            }
            for receipt in try fetch(FetchDescriptor<StoredReceipt>(predicate: #Predicate { $0.category == id })) {
                receipt.category = target
                receipt.categorySource = CategorySource.movedSource(receipt.categorySource, target: target).rawValue
            }
            if ChosenCategory.isCustom(id) {
                try fetch(FetchDescriptor<StoredRule>(predicate: #Predicate { $0.category == id }))
                    .forEach(modelContext.delete)
            }
            try fetch(FetchDescriptor<StoredChosen>(predicate: #Predicate { $0.id == id })).forEach(modelContext.delete)
            try removeTransferPaybacks()
            try saveChanges()
        }
    }

    // MARK: learned rules and layouts

    func learned() throws -> [String: String] {
        Dictionary(try fetch(FetchDescriptor<StoredRule>()).map { ($0.merchant, $0.category) },
                   uniquingKeysWith: { _, last in last })
    }

    func remember(_ rules: [String: String]) throws {
        try updateRules(rules)
        try saveChanges()
    }

    func updateRules(_ rules: [String: String]) throws {
        guard !rules.isEmpty else { return }
        let existing = Dictionary(try fetch(FetchDescriptor<StoredRule>()).map { ($0.merchant, $0) },
                                  uniquingKeysWith: { first, _ in first })
        for (merchant, category) in rules where !merchant.isEmpty {
            if let rule = existing[merchant] { rule.category = category }
            else { modelContext.insert(StoredRule(merchant: merchant, category: category)) }
        }
    }

    func layouts() throws -> [CsvLayout] {
        try fetch(FetchDescriptor<StoredLayout>(sortBy: [SortDescriptor(\.savedAt, order: .reverse)]))
            .compactMap { try? JSONDecoder().decode(CsvLayout.self, from: $0.layout) }
    }

    /// Saves a layout the person confirmed; one confirmed before for the same table is replaced.
    func saveLayout(_ layout: CsvLayout, at date: Date = .now) throws {
        let id = Self.layoutID(layout)
        let data = try JSONEncoder().encode(layout)
        if let saved = try fetch(FetchDescriptor<StoredLayout>(predicate: #Predicate { $0.id == id })).first {
            saved.layout = data
            saved.savedAt = date
        } else {
            modelContext.insert(StoredLayout(id: id, layout: data, savedAt: date))
        }
        try saveChanges()
    }

    static func layoutID(_ layout: CsvLayout) -> String {
        ([layout.separator] + layout.header).joined(separator: "\u{1F}")
    }

    // MARK: payments

    func lastSequence() throws -> Int {
        var last = FetchDescriptor<StoredPayment>(sortBy: [SortDescriptor(\.sequence, order: .reverse)])
        last.fetchLimit = 1
        return try fetch(last).first?.sequence ?? 0
    }

    /// Every payment in booking order (then the order they were added in): the order the sorting rules and the
    /// dashboard get them in.
    func allStoredPayments() throws -> [LedgerPayment] {
        try PickerTiming.measure("ledger.payments") {
            try storedPayments().map(Self.value)
        }
    }

    func allStoredPayment(_ id: String) throws -> LedgerPayment? {
        try fetch(FetchDescriptor<StoredPayment>(predicate: #Predicate { $0.id == id })).first.map(Self.value)
    }

    func accounts() throws -> [LedgerAccount] {
        try fetch(FetchDescriptor<StoredAccount>(sortBy: [SortDescriptor(\.id)])).map(Self.value)
    }

    func account(_ id: String) throws -> LedgerAccount? {
        try fetch(FetchDescriptor<StoredAccount>(predicate: #Predicate { $0.id == id })).first.map(Self.value)
    }

    #if DEBUG
    /// Samples only (`-sampleAccountName`, the App Store screenshots of brief 397): every stored account takes this name,
    /// so a screenshot names no real bank. A later import keeps it, as it keeps any stored account's name. `only`: that
    /// account alone (`-sampleSavingsAccount`).
    func renameAccountsForSample(to name: String, only id: String? = nil) throws {
        for stored in try fetch(FetchDescriptor<StoredAccount>()) where id == nil || stored.id == id { stored.name = name }
        try saveChanges()
    }
    #endif

    func sortingSnapshot(excluding: Set<String> = [], removingImport: UUID? = nil, mergingInto: String? = nil,
                         today: String = LedgerExport.day(.now)) throws -> SortingSnapshot {
        try PickerTiming.measure("ledger.sortingSnapshot") {
            let stored = try allStoredPayments()
            var payments = stored.filter { !excluding.contains($0.id) }
            if let mergingInto, let index = payments.firstIndex(where: { $0.id == mergingInto }) {
                for copy in stored where excluding.contains(copy.id) {
                    payments[index].keyImports?.merge(copy.keyImports ?? [:]) { $0 + $1 }
                }
            }
            let records = try importRecords().filter { $0.id != removingImport }
            if let removingImport {
                for index in payments.indices {
                    var payment = payments[index]
                    guard var keys = payment.keyImports else { continue }
                    keys = keys.compactMapValues { suppliers in
                        let remaining = suppliers.filter { $0 != removingImport }
                        return remaining.isEmpty ? nil : remaining
                    }
                    if keys[payment.key] == nil { payment.primaryKey = keys.keys.min() }
                    payment.keyImports = keys
                    payments[index] = payment
                }
            }
            let spans = importSpans(payments: payments, admission: PaymentAdmission(records))
            let ibans = Dictionary(uniqueKeysWithValues: try accounts().map { ($0.id, $0.iban) })
            return SortingSnapshot(token: batchObserver().token, ids: payments.map(\.id),
                                   payments: payments.map { $0.sorting(accountIban: ibans[$0.account] ?? nil) },
                                   chosen: try chosen().map(\.id), phoneCoverage: .init(today: today, importSpans: spans),
                                   learned: try learned())
        }
    }

    /// Applies `sortPayments`'s results (one per id of `snapshot`, in order) to the payments they concern: every
    /// payment in `fresh` (new from an import); of the others, those without a category, and those whose structural
    /// status changed (a new PayPal export makes the bank's PayPal lines own transfers; a new account's payment pairs
    /// with an older one). A category set by hand never changes, and neither does one sorted before by a shop rule or
    /// a learned merchant (the "also N others?" answer stays as given). A linked payment stays put if it would otherwise
    /// move into Savings or a non-structural transfer. A structural own transfer applies and ends its link.
    /// - Returns: the new category of each payment in `fresh` (nil: not sorted).
    @discardableResult
    func applySort(ids: [String], results: [SortResult], fresh: Set<String>, token: LedgerRevision,
                   saving: Bool = true) throws -> [String: String?] {
        try PickerTiming.measure("ledger.applySort") {
            guard token == batchObserver().token else { throw BatchChangeError.changed }
            guard ids.count == results.count else { throw EngineError.invalidAnswer("sort results do not match") }
            let byID = Dictionary(try fetch(FetchDescriptor<StoredPayment>()).map { ($0.id, $0) },
                                  uniquingKeysWith: { first, _ in first })
            let linked = Self.linkedPayments(byID.values)
            var sortedFresh: [String: String?] = [:]
            do {
                for (id, result) in zip(ids, results) {
                    guard let payment = byID[id] else { continue }
                    let source = sortSource(for: payment, result: result, fresh: fresh.contains(id), linked: linked)
                    guard let source else {
                        if fresh.contains(id), !CategorySource.keeps(payment.categorySource) { sortedFresh[id] = payment.category }
                        continue
                    }
                    if payment.category != result.categoryId { payment.category = result.categoryId }
                    if payment.categorySource != source.rawValue { payment.categorySource = source.rawValue }
                    if let category = result.categoryId { payment.extraCategories.removeAll { $0 == category } }
                    if fresh.contains(id) { sortedFresh[id] = result.categoryId }
                }
                try removeTransferPaybacks()
                if saving, modelContext.hasChanges { try saveChanges() }
            } catch {
                modelContext.rollback()
                throw error
            }
            return sortedFresh
        }
    }

    /// The same rule drives the deletion preview and the actual sort.
    func sortSource(for payment: StoredPayment, result: SortResult, fresh: Bool, linked: Set<String>) -> CategorySource? {
        guard !CategorySource.keeps(payment.categorySource) else { return nil }
        let source = result.categoryId == nil ? CategorySource.none : CategorySource(rawValue: result.source ?? "") ?? .none
        let wasStructural = payment.categorySource == CategorySource.structural.rawValue
        guard fresh || payment.category == nil || wasStructural != (source == .structural) else { return nil }
        let structuralTransfer = source == .structural && result.categoryId == CategoryCatalog.ownTransfers
        if !structuralTransfer, linked.contains(payment.id),
           let category = result.categoryId, transferCategoryIDs.contains(category) { return nil }
        return source
    }

    /// Moves one payment to a category (or Not sorted) and its extra categories (Switch and Add).
    func setCategory(_ id: String, category: String?, extras: [String]? = nil, source: CategorySource) throws {
        guard let payment = try fetch(FetchDescriptor<StoredPayment>(predicate: #Predicate { $0.id == id })).first
        else { throw LedgerError.notFound }
        payment.category = category
        payment.categorySource = (category == nil ? CategorySource.none : source).rawValue
        var kept: [String] = []
        for extra in extras ?? payment.extraCategories where extra != category && !kept.contains(extra) { kept.append(extra) }
        payment.extraCategories = kept
        try removeTransferPaybacks()
        if modelContext.hasChanges { try saveChanges() }
    }

    /// Moves several payments to one category (the "also the N others" answer).
    func move(_ ids: [String], to category: String, source: CategorySource) throws {
        let wanted = Set(ids)
        for payment in try fetch(FetchDescriptor<StoredPayment>()) where wanted.contains(payment.id) {
            guard !CategorySource.keeps(payment.categorySource),
                  payment.categorySource != CategorySource.structural.rawValue else { continue }
            payment.category = category
            payment.categorySource = source.rawValue
            payment.extraCategories.removeAll { $0 == category }
        }
        try removeTransferPaybacks()
        if modelContext.hasChanges { try saveChanges() }
    }

    // MARK: receipts

    /// Every receipt, newest purchase first (then the newest kept).
    func receipts() throws -> [LedgerReceipt] {
        try fetch(FetchDescriptor<StoredReceipt>(sortBy: [SortDescriptor(\.date, order: .reverse),
                                                                       SortDescriptor(\.created, order: .reverse)]))
            .map(Self.value)
    }

    func receipt(_ id: String) throws -> LedgerReceipt? {
        try storedReceipt(id).map(Self.value)
    }

    /// The receipt joined to this payment, if one is.
    func receiptWithBooking(_ id: String) throws -> (receipt: LedgerReceipt?, booking: LedgerPayment?, leftOut: Bool) {
        let receipt = try receipt(id)
        guard let paymentID = receipt?.paymentID, let booking = try allStoredPayment(paymentID)
        else { return (receipt, nil, false) }
        return (receipt, booking, try countedPayment(paymentID) == nil)
    }

    func receipt(joinedTo paymentID: String) throws -> LedgerReceipt? {
        try fetch(FetchDescriptor<StoredReceipt>(predicate: #Predicate { $0.paymentID == paymentID }))
            .first.map(Self.value)
    }

    func addReceipt(_ receipt: LedgerReceipt, learning: ReceiptLearning? = nil,
                    admissionRevision: LedgerRevision? = nil) throws {
        if let admissionRevision, admissionRevision != batchObserver().token { throw BatchChangeError.changed }
        var receipt = receipt
        receipt.paymentID = nil
        try validatePaidFrom(receipt.paidFrom, for: receipt.id)
        receipt.declined = try receipt.declined.filter { try storedPayment($0) != nil }
        try saveReceiptChanges(learning: learning) {
            modelContext.insert(StoredReceipt(receipt))
        }
    }

    /// The payments other receipts are joined to (a payment takes one receipt).
    func takenPayments(besides receiptID: String?) throws -> Set<String> {
        Set(try fetch(FetchDescriptor<StoredReceipt>()).compactMap { $0.id == receiptID ? nil : $0.paymentID })
    }

    /// Checks the purchase and takes the answer on the ledger's executor in a single turn.
    func applyReceiptChoice(_ asMatched: LedgerReceipt, paymentID: String?, declining: [String] = [],
                            automatically: Bool = false, expectedRevision: LedgerRevision? = nil,
                            expectedAdmissionRevision: UInt64? = nil) throws -> ReceiptChoice {
        guard let receipt = try storedReceipt(asMatched.id) else { return .refused(.changed) }
        let now = Self.value(receipt)
        if now.state == .joined {
            if !automatically, let paymentID, now.paymentID == paymentID, try storedPayment(paymentID) != nil {
                return .alreadyJoined
            }
            return .refused(.joined)
        }
        guard now.state == .waiting, !ReceiptEdit.matchesAgain(asMatched, now) else { return .refused(.changed) }
        guard let paymentID else {
            if let expectedAdmissionRevision, expectedAdmissionRevision != importAdmissionRevision { return .refused(.changed) }
            if let expectedRevision, expectedRevision != batchObserver().token { return .refused(.changed) }
            try saveReceiptChanges(learning: nil) {
                for id in declining where !receipt.declined.contains(id) {
                    if try storedPayment(id) != nil { receipt.declined.append(id) }
                }
            }
            return .declined
        }
        guard try automatically || countedPayment(paymentID) != nil else { return .refused(.changed) }
        guard let payment = try storedPayment(paymentID), try self.receipt(joinedTo: paymentID) == nil,
              !automatically || !now.declined.contains(paymentID) else { return .refused(.taken) }
        if let expectedAdmissionRevision, expectedAdmissionRevision != importAdmissionRevision { return .refused(.changed) }
        if let expectedRevision, expectedRevision != batchObserver().token { return .refused(.changed) }

        let gaveCategory: Bool
        // A transfer carries no link of money paid back, and the person moved nothing here: a linked payment stays.
        if payment.category == nil, let category = receipt.category,
           try !transferCategoryIDs.contains(category)
               || !Self.linkedPayments(try fetch(FetchDescriptor<StoredPayment>())).contains(paymentID) {
            gaveCategory = true
        } else {
            gaveCategory = false
        }
        try saveReceiptChanges(learning: nil) {
            receipt.paymentID = paymentID
            receipt.declined.removeAll { $0 == paymentID }
            if gaveCategory, let category = receipt.category {
                payment.category = category
                payment.categorySource = CategorySource.receipt.rawValue
                payment.extraCategories.removeAll { $0 == category }
            }
        }
        return .joined(Self.value(payment), gaveCategory: gaveCategory)
    }

    func receiptMatchInput(_ receipt: LedgerReceipt, declined: [String], countedOnly: Bool) throws
        -> (receipt: MatchReceipt, payments: [MatchPayment], taken: [String]) {
        let taken = try takenPayments(besides: receipt.id).union(declined)
        let rows = try countedOnly ? countedPayments().rows : allStoredPayments()
        let payments = rows.map {
            MatchPayment(id: $0.id, date: $0.bookingDate, amount: $0.amountValue, currency: $0.currency,
                         counterparty: $0.counterparty, description: $0.text)
        }
        let source = MatchReceipt(date: receipt.date, total: receipt.totalValue, currency: receipt.currency, shop: receipt.shop)
        return (source, payments, taken.sorted())
    }

    /// The payments still available after the engine worked on this purchase.
    func availableReceiptPayments(_ asMatched: LedgerReceipt, byHand: Bool, ids: [String]?) throws -> [LedgerPayment]? {
        guard let now = try receipt(asMatched.id), now.state == .waiting,
              !ReceiptEdit.matchesAgain(asMatched, now) else { return nil }
        let taken = try takenPayments(besides: now.id).union(byHand ? [] : now.declined)
        if let ids {
            return try ids.filter { !taken.contains($0) }.compactMap { try byHand ? countedPayment($0) : allStoredPayment($0) }
        }
        return try (byHand ? countedPayments().rows : allStoredPayments()).filter { !taken.contains($0.id) }
    }

    /// The save result follows the store even if someone else joined the receipt while matching was under way.
    func receiptSaved(_ id: String, matched: ReceiptSaved) throws -> ReceiptSaved {
        guard let receipt = try self.receipt(id) else { return .removed }
        if matched == .updated { return .updated }
        if let paymentID = receipt.paymentID, let payment = try self.allStoredPayment(paymentID) {
            if case .joined(let joined, let gave) = matched, joined.id == paymentID {
                return .joined(payment, gaveCategory: gave)
            }
            return .joined(payment, gaveCategory: false)
        }
        if receipt.method == .cash { return .cash }
        if case .question(let question) = matched, !ReceiptEdit.matchesAgain(question.receipt, receipt),
           let available = try self.availableReceiptPayments(receipt, byHand: false, ids: question.options.map(\.id)) {
            let ids = Set(available.map(\.id))
            let options = question.options.filter { ids.contains($0.id) }
            if !options.isEmpty { return .question(ReceiptQuestion(receipt: receipt, options: options)) }
        }
        return .waiting
    }

    /// Unjoins a receipt: it waits for its bank payment again, and a category the payment took from it goes (the
    /// payment is sorted again with the others not sorted).
    func unjoin(_ receiptID: String) throws {
        guard let receipt = try storedReceipt(receiptID) else { throw LedgerError.receiptNotFound }
        if let paymentID = receipt.paymentID {
            takeBackCategory(of: paymentID)
            receipt.declined.removeAll { $0 == paymentID }
        }
        receipt.paymentID = nil
        try saveChanges()
    }

    /// Deletes a receipt or cash entry: its payment, if joined, loses a category it took from it; the cash it covered is
    /// uncovered (the dashboard counts again without it); what was paid from it (cash received) goes back to automatic.
    func deleteReceipt(_ receiptID: String) throws {
        guard let receipt = try storedReceipt(receiptID) else { throw LedgerError.receiptNotFound }
        if let paymentID = receipt.paymentID { takeBackCategory(of: paymentID) }
        try forgetPaidFrom(receiptID, saving: false)
        modelContext.delete(receipt)
        try saveChanges()
    }

    /// The receipts and entries paid from `sourceID` go back to automatic (it is gone, or no source any more).
    func forgetPaidFrom(_ sourceID: String, saving: Bool = true) throws {
        let paid = try fetch(FetchDescriptor<StoredReceipt>(predicate: #Predicate { $0.paidFrom == sourceID }))
        for receipt in paid { receipt.paidFrom = nil }
        if saving { try saveChanges() }
    }

    /// The receipt's category, set by the person (or nil: not sorted).
    func setReceiptCategory(_ receiptID: String, category: String?, source: CategorySource,
                            learning: ReceiptLearning? = nil) throws {
        try saveReceiptChanges(learning: learning) {
            guard let receipt = try storedReceipt(receiptID) else { throw LedgerError.receiptNotFound }
            receipt.category = category
            receipt.categorySource = (category == nil ? CategorySource.none : source).rawValue
            followCategory(of: receipt)
            try removeTransferPaybacks()
        }
    }

    /// Applies corrections to the receipt as stored now. A changed purchase leaves its bank payment and starts over.
    @discardableResult
    func updateReceipt(_ value: LedgerReceipt, learning: ReceiptLearning? = nil,
                       admissionRevision: LedgerRevision? = nil) throws -> LedgerReceipt {
        if let admissionRevision, admissionRevision != batchObserver().token { throw BatchChangeError.changed }
        guard let receipt = try storedReceipt(value.id) else { throw LedgerError.receiptNotFound }
        let before = Self.value(receipt)
        let again = ReceiptEdit.matchesAgain(before, value)
        try saveReceiptChanges(learning: learning) {
            if again {
                if let joined = receipt.paymentID { takeBackCategory(of: joined) }
                receipt.paymentID = nil
                receipt.declined = []
            }
            receipt.date = value.date
            receipt.time = value.date == before.date ? before.time : nil
            receipt.shop = value.shop
            receipt.total = value.total
            receipt.currency = value.currency
            receipt.euroAmount = value.euroAmount
            receipt.method = value.method.rawValue
            receipt.category = value.category
            receipt.categorySource = (value.category == nil ? CategorySource.none : value.categorySource).rawValue
            receipt.direction = value.direction.rawValue
            if value.method != .cash || value.direction != .out {
                receipt.paidFrom = nil
            } else if before.kind == .manual {
                if value.paidFrom != before.paidFrom { try validatePaidFrom(value.paidFrom, for: value.id) }
                receipt.paidFrom = value.paidFrom
            }
            if before.method == .cash, before.direction == .in, value.direction != .in || value.method != .cash {
                try forgetPaidFrom(value.id, saving: false)
            }
            followCategory(of: receipt)
            try removeTransferPaybacks()
        }
        return before
    }

    func setReceiptPaidFrom(_ id: String, to source: String?, admissionRevision: LedgerRevision? = nil) throws {
        if let admissionRevision, admissionRevision != batchObserver().token { throw BatchChangeError.changed }
        guard let receipt = try storedReceipt(id) else { throw LedgerError.receiptNotFound }
        guard receipt.method == ReceiptMethod.cash.rawValue, receipt.direction == ReceiptDirection.out.rawValue else { return }
        guard source != receipt.paidFrom else { return }
        try validatePaidFrom(source, for: id)
        try saveReceiptChanges(learning: nil) { receipt.paidFrom = source }
    }

    private func validatePaidFrom(_ source: String?, for receiptID: String) throws {
        guard let source else { return }
        guard source != receiptID else { throw LedgerError.notFound }
        if try countedPayment(source) != nil { return }
        guard let receipt = try storedReceipt(source), receipt.direction == ReceiptDirection.in.rawValue,
              receipt.method == ReceiptMethod.cash.rawValue else { throw LedgerError.notFound }
    }

    private func saveReceiptChanges(learning: ReceiptLearning?, change: () throws -> Void) throws {
        if let learning, batchObserver().value != learning.revision { throw BatchChangeError.changed }
        do {
            try change()
            if let learning { try updateRules(learning.rules) }
            try saveChanges()
        } catch {
            modelContext.rollback()
            throw error
        }
    }

    /// A joined payment that took its category from this receipt keeps taking it: the receipt's category now, or Not
    /// sorted (then sorted again with the others).
    private func followCategory(of receipt: StoredReceipt) {
        guard let paymentID = receipt.paymentID, let payment = try? storedPayment(paymentID),
              payment.categorySource == CategorySource.receipt.rawValue else { return }
        payment.category = receipt.category
        payment.categorySource = (receipt.category == nil ? CategorySource.none : .receipt).rawValue
        if let category = receipt.category { payment.extraCategories.removeAll { $0 == category } }
    }

    // MARK: shop names the person corrected

    /// The name the person gave the shop read as `read` (normalised, `ShopNames.key`), if they corrected it before.
    func shopName(read: String) throws -> String? {
        try fetch(FetchDescriptor<StoredShopName>(predicate: #Predicate { $0.read == read })).first?.name
    }

    /// Remembers (or replaces) a corrected shop name, or drops one (`ShopNames.Change`).
    func apply(_ change: ShopNames.Change, at date: Date = .now) throws {
        switch change {
        case let .remember(correction):
            let read = correction.read
            if let stored = try fetch(FetchDescriptor<StoredShopName>(predicate: #Predicate { $0.read == read })).first {
                stored.name = correction.name
                stored.saved = date
            } else {
                modelContext.insert(StoredShopName(read: correction.read, name: correction.name, saved: date))
            }
        case let .forget(read):
            try fetch(FetchDescriptor<StoredShopName>(predicate: #Predicate { $0.read == read }))
                .forEach(modelContext.delete)
        }
        try saveChanges()
    }

    /// Every corrected shop name, by the shop as read.
    func shopNames() throws -> [ShopNameCorrection] {
        try fetch(FetchDescriptor<StoredShopName>(sortBy: [SortDescriptor(\.read)]))
            .map { ShopNameCorrection(read: $0.read, name: $0.name) }
    }

    private func takeBackCategory(of paymentID: String) {
        guard let payment = try? storedPayment(paymentID),
              payment.categorySource == CategorySource.receipt.rawValue else { return }
        payment.category = nil
        payment.categorySource = CategorySource.none.rawValue
    }

    private func storedReceipt(_ id: String) throws -> StoredReceipt? {
        try fetch(FetchDescriptor<StoredReceipt>(predicate: #Predicate { $0.id == id })).first
    }

    func storedPayment(_ id: String) throws -> StoredPayment? {
        try fetch(FetchDescriptor<StoredPayment>(predicate: #Predicate { $0.id == id })).first
    }

    // MARK: export and restore

    func export(on date: Date = .now) throws -> LedgerExport {
        let unreadable = try malformedBalanceCount()
        guard unreadable == 0 else { throw LedgerError.unreadableBackupBalances(unreadable) }
        let export = try ledgerExport(on: date)
        try export.validateImports()
        return export
    }

    func malformedBalanceCount() throws -> Int {
        try fetch(FetchDescriptor<StoredAccount>()).count(where: \.hasMalformedTypedBalance)
            + fetch(FetchDescriptor<StoredPayment>()).count(where: \.hasMalformedBalanceEvidence)
    }

    func ledgerExport(on date: Date) throws -> LedgerExport {
        try LedgerExport(exported: LedgerExport.day(date), accounts: try accounts(), payments: try allStoredPayments(),
                     categories: try chosen(),
                     learned: try fetch(FetchDescriptor<StoredRule>(sortBy: [SortDescriptor(\.merchant)]))
                        .map { LearnedRule(merchant: $0.merchant, category: $0.category) },
                     layouts: try fetch(FetchDescriptor<StoredLayout>(sortBy: [SortDescriptor(\.savedAt)]))
                        .compactMap { try? JSONDecoder().decode(CsvLayout.self, from: $0.layout) },
                     receipts: try receipts().reversed(), shopNames: try shopNames(), nameRules: try paymentNames(),
                     fixedCostMarks: fixedCostMarks(), imports: importRecords(), deletionGaps: deletionGaps())
    }

    /// Restores an export: only into a store without data (chosen categories and corrected shop names are replaced:
    /// neither counts as data), checked first, all or nothing.
    func restore(_ export: LedgerExport, catalog: CategoryCatalog) throws {
        guard try summary().isEmpty else { throw LedgerError.notEmpty }
        try export.validate(catalog: catalog)
        guard export.schema >= 7 || !export.payments.contains(where: { !($0.paysBack ?? []).isEmpty })
        else { throw LedgerError.invalidExport("paybacks before schema 7") }
        configurePaybacks(catalog: catalog)
        do {
            try fetch(FetchDescriptor<StoredChosen>()).forEach(modelContext.delete)
            try fetch(FetchDescriptor<StoredShopName>()).forEach(modelContext.delete)
            for account in export.accounts {
                let stored = StoredAccount(id: account.id, name: account.name, iban: account.iban,
                                           bank: account.bank, currency: account.currency)
                stored.typedBalance = account.typedBalance
                modelContext.insert(stored)
            }
            for gap in try fetch(FetchDescriptor<StoredDeletionGap>()) { modelContext.delete(gap) }
            for gap in export.deletionGaps { modelContext.insert(StoredDeletionGap(gap)) }
            let history = export.schema < 11 ? earlierImportHistory(export.payments) : (export.payments, export.imports)
            let imports = history.1.map { record in
                var record = record
                if export.schema < 12 {
                    record.isLeftOut = false
                    record.balanceBreakFirstDay = nil
                    record.balanceBreakLastDay = nil
                    record.skippedBookedCount = nil
                }
                return record
            }
            let admission = PaymentAdmission(imports)
            for record in imports { modelContext.insert(StoredImport(record)) }
            for var payment in history.0 {
                if export.schema < 12, payment.source == "bank" {
                    let originalKey = LedgerPayment.key(account: payment.account, source: payment.source, externalId: payment.externalId)
                    let canonical = payment.bankBalance ?? ImportBookingEvidence.bankGivenBalance(payment.balance, raw: payment.raw)
                    payment.balanceEvidence = admission.legacyBalance(canonical, account: payment.account, originalKey: originalKey,
                        primaryKey: payment.key, suppliers: payment.keyImports?[originalKey] ?? []).map { [$0] }
                }
                modelContext.insert(StoredPayment(payment))
            }
            for category in export.categories {
                // Only one's own keep a look, and only one the app can draw; the others get theirs below.
                let look = category.look.flatMap {
                    ChosenCategory.isCustom(category.id) && OwnCategoryLook.isUsable($0) ? $0 : nil
                }
                modelContext.insert(StoredChosen(id: category.id, customName: category.name, order: category.order,
                                                 look: look,
                                                 side: export.schema >= 5 ? category.side : nil,
                                                 otherSide: export.schema >= 5 && category.otherSide,
                                                 sidesAssigned: export.schema >= 5))
            }
            for rule in export.learned { modelContext.insert(StoredRule(merchant: rule.merchant, category: rule.category)) }
            for (index, layout) in export.layouts.enumerated() {
                modelContext.insert(StoredLayout(id: Self.layoutID(layout), layout: try JSONEncoder().encode(layout),
                                                 savedAt: Date(timeIntervalSince1970: TimeInterval(index))))
            }
            let paymentIDs = Set(export.payments.map(\.id))
            for var receipt in export.receipts {
                receipt.declined = receipt.declined.filter(paymentIDs.contains)
                modelContext.insert(StoredReceipt(receipt))
            }
            for mark in export.fixedCostMarks { modelContext.insert(StoredFixedCostExclusion(mark)) }
            for rule in export.nameRules { modelContext.insert(StoredPaymentName(merchant: rule.merchant, name: rule.name)) }
            for (index, correction) in export.shopNames.enumerated() {
                modelContext.insert(StoredShopName(read: correction.read, name: correction.name,
                                                   saved: Date(timeIntervalSince1970: TimeInterval(index))))
            }
            try Self.giveOwnCategoriesLooks(in: modelContext)
            try Self.giveCategoriesSides(in: modelContext)
            try saveChanges()
        } catch {
            modelContext.rollback()
            throw error
        }
    }

    // MARK: values

    private func storedPayments() throws -> [StoredPayment] {
        try fetch(FetchDescriptor<StoredPayment>(sortBy: [SortDescriptor(\.bookingDate), SortDescriptor(\.sequence)]))
    }

    nonisolated static func value(_ payment: StoredPayment) -> LedgerPayment {
        let keyImports = payment.decodedKeyImports
        let originalKey = LedgerPayment.key(account: payment.account, source: payment.source, externalId: payment.externalId)
        return LedgerPayment(id: payment.id, account: payment.account, source: payment.source, externalId: payment.externalId,
                      bookingDate: payment.bookingDate, valueDate: payment.valueDate, amount: payment.amount,
                      currency: payment.currency, text: payment.text, counterparty: payment.counterparty,
                      counterpartyIban: payment.counterpartyIban, balance: payment.balance,
                      raw: try? JSONDecoder().decode(JSONValue.self, from: payment.raw),
                      category: payment.category,
                      categorySource: CategorySource(rawValue: payment.categorySource) ?? .none,
                      extraCategories: payment.extraCategories, sequence: payment.sequence, ownName: payment.ownName,
                      paysBack: payment.paysBack, importIDs: LedgerPayment.importIDs(in: keyImports ?? [:], primaryKey: payment.key),
                      checkAgainst: payment.checkAgainst, keyImports: keyImports,
                      primaryKey: originalKey == payment.key ? nil : payment.key, bankBalance: payment.bankBalance,
                      balanceEvidence: payment.balanceEvidence.isEmpty ? nil : payment.balanceEvidence)
    }

    private nonisolated static func value(_ receipt: StoredReceipt) -> LedgerReceipt {
        LedgerReceipt(id: receipt.id, date: receipt.date, time: receipt.time, shop: receipt.shop, total: receipt.total,
                      currency: receipt.currency, euroAmount: receipt.euroAmount,
                      method: ReceiptMethod(rawValue: receipt.method) ?? .card, category: receipt.category,
                      categorySource: CategorySource(rawValue: receipt.categorySource) ?? .none, rows: receipt.rows,
                      from: receipt.from, paymentID: receipt.paymentID, declined: receipt.declined,
                      created: receipt.created, direction: ReceiptDirection(rawValue: receipt.direction) ?? .out,
                      kind: ReceiptKind(rawValue: receipt.kind) ?? .receipt, paidFrom: receipt.paidFrom,
                      shopAsRead: receipt.shopAsRead)
    }

    private static func value(_ account: StoredAccount) -> LedgerAccount {
        LedgerAccount(id: account.id, name: account.name, iban: account.iban, bank: account.bank, currency: account.currency, typedBalance: account.typedBalance)
    }
}
