import Foundation
import SwiftData
import os

/// Observes every save on this ledger context, including existing single-row changes and imports. No model schema
/// or export change is needed. The lock also makes the notification callback safe under strict concurrency.
nonisolated final class BatchSaveObserver: @unchecked Sendable {
    let id = UUID()
    private let revision = OSAllocatedUnfairLock<UInt64>(initialState: 0)
    private let saveGate = OSAllocatedUnfairLock(initialState: ())
    // Set only in init and removed in deinit; callbacks touch only the locked revision.
    private var observation: NSObjectProtocol?

    init(context: ModelContext) {
        let identity = ObjectIdentifier(context)
        let token = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: nil, queue: nil) { [weak self] note in
            guard let object = note.object as? ModelContext, ObjectIdentifier(object) == identity else { return }
            self?.revision.withLock { $0 &+= 1 }
        }
        observation = token
    }

    deinit {
        if let observation { NotificationCenter.default.removeObserver(observation) }
    }

    var value: UInt64 { revision.withLock { $0 } }
    var token: LedgerRevision { LedgerRevision(ledger: id, revision: value) }

    func saving<T>(_ save: () throws -> T) rethrows -> T {
        try saveGate.withLockUnchecked { _ in try save() }
    }

    /// Widget and screen publication share the save gate so a commit cannot pass the revision check during a publish.
    @MainActor
    func publish(at token: LedgerRevision, _ publish: () throws -> Void) rethrows -> Bool {
        try saveGate.withLockUnchecked { _ in
            guard token == self.token else { return false }
            try publish()
            return true
        }
    }
}

nonisolated enum BatchLedgerAction: Sendable {
    case switchCategory(String), addCategory(String), rename(String, BatchRenameScope)
    case editCategories(added: [String], removed: [String], dropCurrent: String?, promote: Set<String> = [])
    var kind: BatchChangeKind {
        switch self {
        case .switchCategory: .switchCategory
        case .addCategory, .editCategories: .addCategory
        case .rename: .rename
        }
    }
    var category: String? {
        switch self {
        case let .switchCategory(name), let .addCategory(name): name
        case let .editCategories(added, _, _, _): added.first
        case .rename: nil
        }
    }
}

/// Private value token never leaves memory. Snapshot equality supplements the ledger context's save revision.
/// Undo restores category/source/extras, own names, links, rules and the list's ticks that this action changed.
nonisolated struct BatchLedgerUndo: Sendable {
    let ledger: UUID
    let revision: UInt64
    let before: LedgerExport
    let after: LedgerExport
}

nonisolated struct BatchFollowUpPlan: Sendable {
    let ids: Set<String>
    let keys: [String]
    var unsortedIDs: Set<String> = []
    var offersNewPayments: Bool { !changesExtras && (ids.isEmpty || ids != unsortedIDs) }
    var switching: Set<String> = []
    let target: String
    let categoryName: String
    let shopCount: Int
    let shop: String?
    var added: [String] = []
    var removed: [String] = []
    var addedNames: [String] = []
    var removedNames: [String] = []
    var selectedCount = 1
    var learnsMultipleShops = false
    var changesExtras: Bool { !added.isEmpty || !removed.isEmpty }
}

nonisolated struct BatchLedgerResult: Sendable {
    let changed: BatchCounts
    let skipped: BatchCounts
    let undo: BatchLedgerUndo
    var followUp: BatchFollowUpPlan? = nil
}

extension PhoneLedger {
    func batchObserver() -> BatchSaveObserver {
        if let batchSaveObserver { return batchSaveObserver }
        let observer = BatchSaveObserver(context: modelContext)
        batchSaveObserver = observer
        return observer
    }

    func batchSnapshot() throws -> LedgerExport { try ledgerExport(on: Date(timeIntervalSince1970: 0)) }

    /// One actor operation for all rows. Awaited engine work precedes every mutation; a save revision check catches
    /// reentrant changes during those awaits. All fetching, planning, applying and snapshot lifetimes stay off main.
    /// `ticking`: a default category the action also adds to the list if it isn't ticked (the quick sort's suggestion,
    /// brief 387), in the same save and the same undo.
    func changeBatch(ids: Set<String>, action: BatchLedgerAction, engine: AresiumEngine, catalog: CategoryCatalog,
                     language: AppLanguage = .current, span: BatchSpan = .oneMonth,
                     learnImmediately: Bool = false, ticking: String? = nil,
                     expectedRevision: LedgerRevision? = nil, offerOnOtherSide: Set<String> = []) async throws -> BatchLedgerResult {
        assert(!Thread.isMainThread)
        let timing = PickerTiming.begin("batch.change")
        defer { timing.end() }
        configurePaybacks(catalog: catalog)
        let observer = batchObserver(), revision = observer.value
        if let expectedRevision, expectedRevision != observer.token { throw BatchChangeError.changed }
        let before = try batchSnapshot()
        let selected = try batchSelected(ids, from: before, span: span)
        var list = PhoneCategoryList(catalog: catalog, chosen: before.categories, language: language)
        let ticking = ticking.flatMap { list.unlistedDefaults.contains($0) ? $0 : nil }
        if let ticking {
            list = PhoneCategoryList(catalog: catalog, chosen: before.categories + [ChosenCategory(id: ticking, order: .max)],
                                     language: language)
        }
        let target: String?
        if let name = action.category {
            guard let id = list.id(named: name) else { throw LedgerError.notFound }
            target = id
        } else { target = nil }

        // Add may switch just the rows in the list's current category, plus any unsorted rows.
        let edit: (added: [String], removed: [String], drop: String?, promote: Set<String>)?
        switch action {
        case let .addCategory(name): edit = ([name], [], nil, [])
        case let .editCategories(added, removed, drop, promote): edit = (added, removed, drop, promote)
        default: edit = nil
        }
        // Own transfers and Savings & investing are never added as an extra; one a payment has from before may stay or go.
        func categoryIDs(_ names: [String]) throws -> [String] {
            try names.map { name in
                guard let id = list.id(named: name),
                      !CategoryCatalog.alwaysThere.contains(id)
                          || selected.payments.contains(where: { $0.extraCategories.contains(id) })
                else { throw LedgerError.notFound }
                return id
            }
        }
        let added = try categoryIDs(edit?.added ?? []), removed = try categoryIDs(edit?.removed ?? [])
        let drop: String?
        if let name = edit?.drop {
            guard let id = list.id(named: name) else { throw LedgerError.notFound }
            drop = id
        } else { drop = nil }
        let switchingPayments: [LedgerPayment]
        let switchingReceipts: [LedgerReceipt]
        if case .switchCategory = action {
            switchingPayments = selected.payments
            switchingReceipts = selected.receipts
        } else if let edit, let target {
            switchingPayments = selected.payments.filter {
                $0.category != target && ($0.category == nil || (drop != nil && $0.category == drop)
                                          || edit.promote.contains($0.id))
            }
            switchingReceipts = selected.receipts.filter {
                $0.category != target && ($0.category == nil || (drop != nil && $0.category == drop))
            }
        } else { switchingPayments = []; switchingReceipts = [] }
        let switching = Set(switchingPayments.map(\.id) + switchingReceipts.map(\.id))
        var learned: [String: String] = [:]
        var snapshot: ShopSnapshot?
        if !switching.isEmpty, let target {
            var corrections = switchingPayments.map { $0.sorting(raw: false) }
            corrections += switchingReceipts.filter { $0.kind == .receipt && $0.category != target }.compactMap { receipt in
                guard let shop = receipt.shop, !shop.isEmpty else { return nil }
                return SortingPayment(counterparty: shop, description: shop, source: "bank", account: "receipt",
                                      amount: -receipt.totalValue, currency: receipt.currency, date: receipt.date)
            }
            learned = try await engine.learn(corrections, categoryID: target)
            snapshot = try await shopSnapshot(engine: engine)
        } else {
            switch action {
            case .rename(_, .shops), .addCategory, .editCategories: snapshot = try await shopSnapshot(engine: engine)
            default: break
            }
        }
        // Do not apply an answer computed from rows changed while the engine was working.
        guard observer.value == revision else { throw BatchChangeError.changed }
        let payments = try fetch(FetchDescriptor<StoredPayment>())
        let receipts = try fetch(FetchDescriptor<StoredReceipt>())
        let byID = Dictionary(uniqueKeysWithValues: payments.map { ($0.id, $0) })
        var changed = BatchCounts(), skipped = BatchCounts()
        var followUp: BatchFollowUpPlan?
        if let snapshot, let target {
            followUp = batchFollowUp(snapshot, learnedKeys: Set(learned.keys), excluding: ids,
                                     switching: switching, target: target, name: action.category ?? "",
                                     learnImmediately: learnImmediately)
        }
        let source: CategorySource = followUp != nil && !learnImmediately ? .single : .manual
        do {
            if let ticking { insertChosen(ticking, after: try fetch(FetchDescriptor<StoredChosen>())) }
            for name in offerOnOtherSide {
                guard let id = list.id(named: name) else { throw LedgerError.notFound }
                try setOtherSide(true, for: id, saving: false)
            }
            // Both Switch and Add/Remove use this same mutation, learning and shop-follow-up path.
            for payment in payments where switching.contains(payment.id) {
                payment.category = target
                payment.categorySource = source.rawValue
                payment.extraCategories.removeAll { $0 == target }
                changed.bankPayments += 1
            }
            for receipt in receipts where switching.contains(receipt.id) {
                receipt.category = target
                receipt.categorySource = source.rawValue
                if receipt.kind == ReceiptKind.manual.rawValue { changed.cashEntries += 1 }
                else { changed.receipts += 1 }
                if let paymentID = receipt.paymentID, let payment = byID[paymentID],
                   payment.categorySource == CategorySource.receipt.rawValue {
                    payment.category = target
                    payment.extraCategories.removeAll { $0 == target }
                }
            }
            if source == .manual { try updateRules(learned) }
            switch action {
            case .switchCategory: break
            case .addCategory, .editCategories:
                for receipt in selected.receipts where !switching.contains(receipt.id) {
                    if receipt.kind == .manual { skipped.cashEntries += 1 } else { skipped.receipts += 1 }
                }
                for payment in payments where ids.contains(payment.id) {
                    let old = payment.extraCategories
                    payment.extraCategories.removeAll { removed.contains($0) || $0 == payment.category }
                    for category in added where category != payment.category && !payment.extraCategories.contains(category) {
                        payment.extraCategories.append(category)
                    }
                    if !switching.contains(payment.id) {
                        if payment.extraCategories == old { skipped.bankPayments += 1 }
                        else { changed.bankPayments += 1 }
                    }
                }
                if switching.isEmpty, let snapshot, let edit {
                    let adding = zip(added, edit.added).filter { category, _ in
                        selected.payments.contains { $0.category != category && !$0.extraCategories.contains(category) }
                    }
                    let removing = zip(removed, edit.removed).filter { category, _ in
                        selected.payments.contains { $0.extraCategories.contains(category) }
                    }
                    followUp = extrasFollowUp(snapshot, selected: ids, added: adding.map(\.0), removed: removing.map(\.0),
                                              addedNames: adding.map(\.1), removedNames: removing.map(\.1))
                }
            case let .rename(name, scope):
                skipped = BatchCounts(receipts: selected.receipts.filter { $0.kind == .receipt }.count,
                                      cashEntries: selected.receipts.filter { $0.kind == .manual }.count)
                let normalized = PaymentNames.normalized(name)
                let own = normalized.isEmpty ? nil : normalized
                var merchants: [String: String] = [:] // identity -> one selected exact key, deterministic ledger order
                if let snapshot {
                    for (payment, key) in zip(snapshot.payments, snapshot.paymentKeys)
                        where ids.contains(payment.id) && !key.isEmpty {
                        merchants[snapshot.shops.identity(key)] = key
                    }
                    let rules = try fetch(FetchDescriptor<StoredPaymentName>())
                    for rule in rules where merchants[snapshot.shops.identity(rule.merchant)] != nil {
                        modelContext.delete(rule)
                    }
                    if let own {
                        for key in merchants.values { modelContext.insert(StoredPaymentName(merchant: key, name: own)) }
                    }
                }
                let keys = snapshot.map { Dictionary(uniqueKeysWithValues: zip($0.payments.map(\.id), $0.paymentKeys)) } ?? [:]
                for payment in payments where ids.contains(payment.id) {
                    // Shop scope clears the selected override; keyless payments still get their own name.
                    payment.ownName = scope == .shops && !(keys[payment.id] ?? "").isEmpty ? nil : own
                    changed.bankPayments += 1
                }
            }
            followUp?.selectedCount = changed.total
            try removeTransferPaybacks()
            try saveChanges()
        } catch {
            modelContext.rollback()
            throw error
        }
        let after = try batchSnapshot()
        return BatchLedgerResult(changed: changed, skipped: skipped,
                                 undo: BatchLedgerUndo(ledger: observer.id, revision: observer.value, before: before, after: after),
                                 followUp: followUp)
    }

    /// One direction always; one month unless `span` allows every month (brief 99's group of one name).
    private func batchSelected(_ ids: Set<String>, from snapshot: LedgerExport, span: BatchSpan = .oneMonth) throws
        -> (payments: [LedgerPayment], receipts: [LedgerReceipt]) {
        let admission = PaymentAdmission(snapshot.imports)
        let counted = Set(snapshot.payments.compactMap { payment -> String? in
            guard let membership = admission.membership(payment), admission.includes(membership) else { return nil }
            return payment.id
        })
        let payments = snapshot.payments.filter { ids.contains($0.id) && counted.contains($0.id) }
        let receipts = snapshot.receipts.filter { ids.contains($0.id) && ($0.paymentID.map(counted.contains) ?? true) }
        guard !ids.isEmpty else { throw BatchChangeError.invalidSelection }
        guard payments.count + receipts.count == ids.count else { throw BatchChangeError.changed }
        let directions = Set(payments.map { $0.amountValue > 0 ? "in" : "out" }
            + receipts.map { $0.direction.rawValue })
        let months = Set(payments.map { String($0.bookingDate.prefix(7)) } + receipts.map { String($0.date.prefix(7)) })
        guard directions.count == 1, span == .allMonths || months.count == 1 else { throw BatchChangeError.invalidSelection }
        return (payments, receipts)
    }

    private func batchFollowUp(_ snapshot: ShopSnapshot, learnedKeys: Set<String>, excluding selected: Set<String>,
                               switching: Set<String>, target: String, name: String,
                               learnImmediately: Bool) -> BatchFollowUpPlan? {
        let identities = Set(learnedKeys.filter { !$0.isEmpty }.map(snapshot.shops.ruleIdentity))
        guard !identities.isEmpty else { return nil }
        var ids = Set<String>(), unsorted = Set<String>()
        var movingShops = Set<ShopIdentities.RuleIdentity>(), titles: [ShopIdentities.RuleIdentity: String] = [:]
        let keys = snapshot.shops.ruleKeys(for: identities)
        var conflicting = keys.contains { key in snapshot.learned[key].map { $0 != target } ?? false }
        for (payment, key) in zip(snapshot.payments, snapshot.paymentKeys) {
            let identity = snapshot.shops.ruleIdentity(key)
            guard !key.isEmpty, identities.contains(identity) else { continue }
            titles[identity] = payment.place
            guard !selected.contains(payment.id) else { continue }
            if (payment.categorySource == .manual || payment.categorySource == .single),
               payment.category != target { conflicting = true }
            guard !CategorySource.keeps(payment.categorySource.rawValue),
                  payment.categorySource != .structural, payment.category != CategoryCatalog.ownTransfers,
                  payment.category != target else { continue }
            ids.insert(payment.id)
            if payment.category == nil { unsorted.insert(payment.id) }
            movingShops.insert(identity)
        }
        for (receipt, key) in zip(snapshot.receipts, snapshot.receiptKeys)
            where identities.contains(snapshot.shops.ruleIdentity(key)) {
            let identity = snapshot.shops.ruleIdentity(key)
            if titles[identity] == nil { titles[identity] = receipt.shop }
            if !selected.contains(receipt.id), (receipt.categorySource == .manual || receipt.categorySource == .single),
               receipt.category != target { conflicting = true }
        }
        guard !ids.isEmpty || (!learnImmediately && conflicting) else { return nil }
        let askedShops = ids.isEmpty ? identities : movingShops
        return BatchFollowUpPlan(ids: ids, keys: keys, unsortedIDs: unsorted, switching: switching, target: target,
                                 categoryName: name, shopCount: askedShops.count,
                                 shop: askedShops.count == 1 ? askedShops.first.flatMap { titles[$0] } : nil,
                                 learnsMultipleShops: identities.count > 1)
    }

    /// Extras may change manual and receipt-set bank rows too; they never change the primary or learn rules.
    private func extrasFollowUp(_ snapshot: ShopSnapshot, selected: Set<String>, added: [String], removed: [String],
                                addedNames: [String], removedNames: [String]) -> BatchFollowUpPlan? {
        let identities = Set(zip(snapshot.payments, snapshot.paymentKeys).compactMap { payment, key in
            selected.contains(payment.id) && !key.isEmpty ? snapshot.shops.identity(key) : nil
        }.filter { !$0.isEmpty })
        var ids = Set<String>(), shops = Set<String>(), titles: [String: String] = [:]
        for (payment, key) in zip(snapshot.payments, snapshot.paymentKeys) {
            let identity = snapshot.shops.identity(key)
            guard !key.isEmpty, identities.contains(identity) else { continue }
            titles[identity] = payment.place
            guard !selected.contains(payment.id), payment.category != CategoryCatalog.ownTransfers,
                  payment.categorySource != .structural else { continue }
            if added.contains(where: { $0 != payment.category && !payment.extraCategories.contains($0) })
                || removed.contains(where: { payment.extraCategories.contains($0) }) {
                ids.insert(payment.id)
                shops.insert(identity)
            }
        }
        guard !ids.isEmpty else { return nil }
        return BatchFollowUpPlan(ids: ids, keys: [], target: "", categoryName: addedNames.first ?? removedNames.first ?? "",
                                 shopCount: shops.count, shop: shops.count == 1 ? shops.first.flatMap { titles[$0] } : nil,
                                 added: added, removed: removed, addedNames: addedNames, removedNames: removedNames)
    }

    func batchRenameInfo(ids: Set<String>, engine: AresiumEngine) async throws -> BatchRenameInfo {
        let observer = batchObserver(), revision = observer.value
        let before = try batchSnapshot()
        let selected = try batchSelected(ids, from: before)
        let snapshot = try await shopSnapshot(engine: engine)
        guard observer.value == revision else { throw BatchChangeError.changed }
        let identities = Set(zip(snapshot.payments, snapshot.paymentKeys).compactMap { payment, key in
            ids.contains(payment.id) && !key.isEmpty ? snapshot.shops.identity(key) : nil
        }.filter { !$0.isEmpty })
        let other = zip(snapshot.payments, snapshot.paymentKeys).filter { payment, key in
            !ids.contains(payment.id) && !key.isEmpty && identities.contains(snapshot.shops.identity(key))
        }.count
        return BatchRenameInfo(bankPaymentCount: selected.payments.count, otherPaymentCount: other, shopCount: identities.count,
                               skipped: BatchCounts(receipts: selected.receipts.filter { $0.kind == .receipt }.count,
                                                    cashEntries: selected.receipts.filter { $0.kind == .manual }.count),
                               revision: observer.token)
    }

    private func canUndoBatch(_ token: BatchLedgerUndo) throws -> Bool {
        let observer = batchObserver()
        guard token.ledger == observer.id, token.revision == observer.value else { return false }
        return try batchSnapshot() == token.after
    }

    func applyBatchFollowUp(_ plan: BatchFollowUpPlan, answer: CategoryFollowUpAnswer, undo token: BatchLedgerUndo) throws -> BatchLedgerResult {
        assert(!Thread.isMainThread)
        guard try canUndoBatch(token) else { throw BatchChangeError.changed }
        guard answer == .all || (answer == .newPayments && plan.offersNewPayments) else {
            throw BatchChangeError.unavailable
        }
        let moving = answer == .all ? plan.ids : plan.unsortedIDs
        do {
            let payments = try fetch(FetchDescriptor<StoredPayment>())
            for payment in payments where moving.contains(payment.id) {
                if plan.changesExtras {
                    payment.extraCategories.removeAll { plan.removed.contains($0) }
                    for category in plan.added where category != payment.category && !payment.extraCategories.contains(category) {
                        payment.extraCategories.append(category)
                    }
                } else {
                    payment.category = plan.target
                    payment.categorySource = CategorySource.learned.rawValue
                    payment.extraCategories.removeAll { $0 == plan.target }
                }
            }
            if !plan.changesExtras {
                for payment in payments where plan.switching.contains(payment.id) {
                    payment.categorySource = CategorySource.manual.rawValue
                }
                for receipt in try fetch(FetchDescriptor<StoredReceipt>()) where plan.switching.contains(receipt.id) {
                    receipt.categorySource = CategorySource.manual.rawValue
                }
                try updateRules(Dictionary(uniqueKeysWithValues: plan.keys.map { ($0, plan.target) }))
            }
            try removeTransferPaybacks()
            try saveChanges()
        } catch { modelContext.rollback(); throw error }
        let observer = batchObserver()
        return BatchLedgerResult(changed: BatchCounts(bankPayments: moving.count), skipped: BatchCounts(),
                                 undo: BatchLedgerUndo(ledger: observer.id, revision: observer.value,
                                                       before: token.before, after: try batchSnapshot()))
    }

    /// Validate the entire token before touching any row or rule. Refusal performs no writes, including no partial
    /// restoration of a selection whose other payments still match. A change-and-change-back also invalidates it.
    func undoBatch(_ token: BatchLedgerUndo) throws -> Bool {
        assert(!Thread.isMainThread)
        guard try canUndoBatch(token) else { return false }
        let before = token.before, after = token.after
        let oldPayments = Dictionary(uniqueKeysWithValues: before.payments.map { ($0.id, $0) })
        let newPayments = Dictionary(uniqueKeysWithValues: after.payments.map { ($0.id, $0) })
        let oldReceipts = Dictionary(uniqueKeysWithValues: before.receipts.map { ($0.id, $0) })
        let newReceipts = Dictionary(uniqueKeysWithValues: after.receipts.map { ($0.id, $0) })
        do {
            for payment in try fetch(FetchDescriptor<StoredPayment>()) {
                guard let old = oldPayments[payment.id], let new = newPayments[payment.id], old != new else { continue }
                payment.category = old.category
                payment.categorySource = old.categorySource.rawValue
                payment.extraCategories = old.extraCategories
                payment.ownName = old.ownName
                payment.paysBack = old.paysBack
            }
            for receipt in try fetch(FetchDescriptor<StoredReceipt>()) {
                guard let old = oldReceipts[receipt.id], old != newReceipts[receipt.id] else { continue }
                receipt.category = old.category
                receipt.categorySource = old.categorySource.rawValue
            }
            // Category removal's undo restores its list entry as well as its payments and learned rules; the undo of an
            // action that ticked a category takes that entry back.
            let currentCategories = Set(try chosen().map(\.id))
            let ticked = Set(after.categories.map(\.id)).subtracting(before.categories.map(\.id))
            for entry in try fetch(FetchDescriptor<StoredChosen>()) where ticked.contains(entry.id) {
                modelContext.delete(entry)
            }
            for category in before.categories where !currentCategories.contains(category.id) {
                modelContext.insert(StoredChosen(id: category.id, customName: category.name, order: category.order,
                                                 look: category.look, side: category.side, otherSide: category.otherSide))
            }
            let oldRules = Dictionary(uniqueKeysWithValues: before.learned.map { ($0.merchant, $0.category) })
            let newRules = Dictionary(uniqueKeysWithValues: after.learned.map { ($0.merchant, $0.category) })
            let changedKeys = Set(oldRules.keys).union(newRules.keys).filter { oldRules[$0] != newRules[$0] }
            let storedRules = try fetch(FetchDescriptor<StoredRule>())
            for rule in storedRules where changedKeys.contains(rule.merchant) { modelContext.delete(rule) }
            for key in changedKeys {
                if let category = oldRules[key] { modelContext.insert(StoredRule(merchant: key, category: category)) }
            }
            let oldNames = Dictionary(uniqueKeysWithValues: before.nameRules.map { ($0.merchant, $0.name) })
            let newNames = Dictionary(uniqueKeysWithValues: after.nameRules.map { ($0.merchant, $0.name) })
            let changedNames = Set(oldNames.keys).union(newNames.keys).filter { oldNames[$0] != newNames[$0] }
            for rule in try fetch(FetchDescriptor<StoredPaymentName>()) where changedNames.contains(rule.merchant) {
                modelContext.delete(rule)
            }
            for key in changedNames {
                if let name = oldNames[key] { modelContext.insert(StoredPaymentName(merchant: key, name: name)) }
            }
            if before.fixedCostMarks != after.fixedCostMarks {
                for mark in try fetch(FetchDescriptor<StoredFixedCostExclusion>()) { modelContext.delete(mark) }
                for mark in before.fixedCostMarks { modelContext.insert(StoredFixedCostExclusion(mark)) }
            }
            try saveChanges()
        } catch { modelContext.rollback(); throw error }
        return true
    }
}
