import Foundation
import SwiftData

extension PhoneLedger {
    func configurePaybacks(catalog: CategoryCatalog) {
        transferCategoryIDs = Set((catalog.defaults + catalog.builtIns).filter { $0.kind == "transfer" }.map(\.id))
    }

    /// `names`: the search's spellings (the shops' name rules, which take the engine's shop identities). Eligibility,
    /// rests and the suggestions need none of them, so a payment's page and the suggestions skip that work (brief 203:
    /// measured on the simulator at 5,000 payments, the state took 489 ms with the names).
    func paybackCandidates(engine: AresiumEngine, catalog: CategoryCatalog, today: String, preferences: DashboardPreferences,
                           names: Bool = true) async throws -> [PaybackCandidate] {
        configurePaybacks(catalog: catalog)
        let counted = try countedPayments()
        let stored = try allStoredPayments()
        let dashboard = try await dashboard(engine: engine, catalog: catalog, language: .current, today: today, preferences: preferences)
        let shopNames: [String: String]
        if names {
            let snapshot = try await shopSnapshot(engine: engine, counted: counted)
            let rules = snapshot.shops.rules(snapshot.names)
            shopNames = Dictionary(uniqueKeysWithValues: zip(snapshot.payments, snapshot.paymentKeys).compactMap { payment, key in
                rules[key].map { (payment.id, $0) }
            })
        } else { shopNames = [:] }
        guard counted.token == batchObserver().token, counted.token == dashboard.ledgerRevision else { throw BatchChangeError.changed }
        return Paybacks.candidates(dashboard: dashboard, payments: stored, transferIDs: transferCategoryIDs,
                                  shopNames: shopNames, countedIDs: Set(counted.rows.filter { $0.bookingDate <= today }.map(\.id)),
                                  includeReservedLinks: true)
    }

    @discardableResult
    func validatePaybackGraph(_ export: LedgerExport, engine: AresiumEngine, catalog: CategoryCatalog,
                              today: String) async throws -> Set<String> {
        guard export.payments.contains(where: { !($0.paysBack ?? []).isEmpty }) else { return [] }
        let list = PhoneCategoryList(catalog: catalog, chosen: export.categories)
        try Paybacks.validateStored(payments: export.payments, transferIDs: Set(list.sortingIDs.filter(list.isTransfer)))
        let history = export.schema < 11 ? earlierImportHistory(export.payments) : (export.payments, export.imports)
        let admission = PaymentAdmission(history.1.map { record in
            var included = record
            included.isLeftOut = false
            return included
        })
        let spans = importSpans(payments: history.0, admission: admission)
        let context = transferContext(payments: history.0, accounts: export.accounts, transactionIDs: Set(export.payments.map(\.id)))
        let ledger = EnginePhoneLedger(importSpans: spans, excludedPaymentIds: [], transferContext: context,
                                       accounts: [], balanceObservations: [], balanceBreaks: [])
        let input = PhoneDashboard.input(payments: export.payments, list: list, today: today,
                                         receipts: export.receipts, phoneLedger: ledger)
        // The stored graph above checks directions, endpoints and reserves every linked cent. All-date
        // normalization can make an otherwise valid bank booking a PayPal transfer, suspending its links.
        let ignored = try await engine.validatePaybackLinks(input)
        guard ignored.allSatisfy({ $0.reason == "target-transfer" || $0.reason == "payer-transfer" })
        else { throw PaybackError.invalidPayment }
        return Set(ignored.map { $0.reason == "target-transfer" ? $0.to : $0.from })
    }

    /// No awaited work after the revision check: validation and one save are an atomic ledger operation.
    func changePayback(from: String, to: String, amount: Double?, engine: AresiumEngine, catalog: CategoryCatalog,
                       today: String, preferences: DashboardPreferences) async throws -> BatchLedgerUndo {
        let observer = batchObserver(), revision = observer.value
        let before = try batchSnapshot()
        guard let payer = before.payments.first(where: { $0.id == from }) else { throw PaybackError.invalidPayment }
        var links = payer.paysBack ?? []
        let previous = links.first(where: { $0.payment == to }).flatMap { Double($0.amount) } ?? 0
        if let amount {
            guard let requested = Paybacks.cents(amount), requested > 0 else { throw PaybackError.invalidAmount }
            let candidates = try await paybackCandidates(engine: engine, catalog: catalog, today: today, preferences: preferences,
                                                         names: false)
            guard observer.value == revision else { throw BatchChangeError.changed }
            guard from != to, let incoming = candidates.first(where: { $0.transaction.id == from }),
                  let expense = candidates.first(where: { $0.transaction.id == to }),
                  incoming.state.direction == .moneyIn, expense.state.direction == .moneyOut else { throw PaybackError.invalidPayment }
            let old = Paybacks.cents(previous) ?? 0
            guard requested <= Paybacks.cents(incoming.state.rest)! + old else { throw PaybackError.payerLimit }
            guard requested <= Paybacks.cents(expense.state.rest)! + old else { throw PaybackError.expenseLimit }
            let link = LedgerPayback(payment: to, amount: Paybacks.stored(requested))
            if let index = links.firstIndex(where: { $0.payment == to }) { links[index] = link }
            else { links.append(link) }
        } else {
            guard links.contains(where: { $0.payment == to }) else { throw PaybackError.missingLink }
            links.removeAll { $0.payment == to }
        }
        var proposed = before
        if let index = proposed.payments.firstIndex(where: { $0.id == from }) {
            proposed.payments[index].paysBack = links.isEmpty ? nil : links
        }
        if amount != nil { try await validatePaybackGraph(proposed, engine: engine, catalog: catalog, today: today) }
        guard observer.value == revision else { throw BatchChangeError.changed }
        guard let payment = try fetch(FetchDescriptor<StoredPayment>(predicate: #Predicate { $0.id == from })).first
        else { throw PaybackError.invalidPayment }
        do {
            payment.paysBack = links.isEmpty ? nil : links
            try saveChanges()
        } catch { modelContext.rollback(); throw error }
        return BatchLedgerUndo(ledger: observer.id, revision: observer.value, before: before, after: try batchSnapshot())
    }

    func storedPaybackLinks(for id: String, matching dashboard: Dashboard) throws -> [PaybackDetailLink] {
        guard dashboard.ledgerRevision == batchObserver().token else { throw BatchChangeError.changed }
        let stored = try allStoredPayments()
        let rows = Dictionary(uniqueKeysWithValues: stored.map { ($0.id, $0) })
        guard let payment = rows[id] else { return [] }
        let links: [(String, String)]
        if payment.amountValue > 0 {
            links = (payment.paysBack ?? []).map { ($0.payment, $0.amount) }
        } else {
            links = stored.flatMap { payer in
                (payer.paysBack ?? []).filter { $0.payment == id }.map { (payer.id, $0.amount) }
            }
        }
        return links.compactMap { otherID, amount in
            guard let other = rows[otherID], let euros = Double(amount) else { return nil }
            return PaybackDetailLink(payment: otherID, place: other.place, date: other.bookingDate,
                                     amount: other.amountValue, linkedAmount: euros, dormant: true)
        }
    }

    /// Both ends of every link of money paid back: what pays back, and what it pays for.
    static func linkedPayments(_ payments: some Sequence<StoredPayment>) -> Set<String> {
        var ids = Set<String>()
        for payment in payments {
            guard let links = payment.paysBack, !links.isEmpty else { continue }
            ids.insert(payment.id)
            ids.formUnion(links.map(\.payment))
        }
        return ids
    }

    /// Run inside the person's own category changes and the automatic sort, before their save (a sort moves a linked
    /// payment only into a structural own transfer, `applySort`). Incoming links are kept on their owners, so both ends
    /// are removed together and included in the operation's normal snapshot undo.
    func removeTransferPaybacks() throws {
        let payments = try fetch(FetchDescriptor<StoredPayment>())
        let transfers = Set(payments.filter { $0.category.map(transferCategoryIDs.contains) ?? false }.map(\.id))
        guard !transfers.isEmpty else { return }
        for payment in payments where payment.paysBack != nil {
            let links = Self.paybacksOutsideTransfers(payment.paysBack ?? [], from: payment.id, transfers: transfers)
            if links != payment.paysBack { payment.paysBack = links.isEmpty ? nil : links }
        }
    }

    static func paybacksOutsideTransfers(_ links: [LedgerPayback], from payer: String, transfers: Set<String>) -> [LedgerPayback] {
        transfers.contains(payer) ? [] : links.filter { !transfers.contains($0.payment) }
    }

    func unchooseWithUndo(_ id: String, moveTo target: String?, sorting: Bool,
                          engine: AresiumEngine, catalog: CategoryCatalog, today: String = LedgerExport.day(.now)) async throws -> BatchLedgerUndo {
        let observer = batchObserver(), revision = observer.value
        let before = try batchSnapshot()
        let list = PhoneCategoryList(catalog: catalog, chosen: before.categories.filter { $0.id != id })
        let ibans = Dictionary(uniqueKeysWithValues: before.accounts.map { ($0.id, $0.iban) })
        let learned = Dictionary(uniqueKeysWithValues: before.learned.filter {
            !ChosenCategory.isCustom(id) || $0.category != id
        }.map { ($0.merchant, $0.category) })
        let results: [SortResult]?
        if sorting && !before.payments.isEmpty {
            let spans = importSpans(payments: before.payments, admission: PaymentAdmission(before.imports))
            results = try await engine.sortPayments(before.payments.map { $0.sorting(accountIban: ibans[$0.account] ?? nil) },
                categories: list.sortingIDs, learned: learned, localPlaces: true,
                phoneCoverage: EnginePhoneCoverage(today: today, importSpans: spans))
        } else { results = nil }
        guard observer.value == revision else { throw BatchChangeError.changed }
        try unchoose(id, moveTo: target)
        if let results { try applySort(ids: before.payments.map(\.id), results: results, fresh: [], token: observer.token) }
        return BatchLedgerUndo(ledger: observer.id, revision: observer.value, before: before, after: try batchSnapshot())
    }
}

nonisolated struct PaybackLedgerResult: Sendable {
    let plan: PaybackPlan
    let undo: BatchLedgerUndo
}

extension PhoneLedger {
    func paybackGroup(ids: Set<String>, engine: AresiumEngine, catalog: CategoryCatalog,
                      today: String, preferences: DashboardPreferences) async throws -> PaybackGroup? {
        let observer = batchObserver(), revision = observer.value
        configurePaybacks(catalog: catalog)
        let dashboard = try await dashboard(engine: engine, catalog: catalog, language: .current,
                                            today: today, preferences: preferences)
        guard observer.value == revision else { throw BatchChangeError.changed }
        return Paybacks.group(ids: ids, dashboard: dashboard, payments: try allStoredPayments(), transferIDs: transferCategoryIDs,
                              revision: PaybackRevision(ledger: observer.id, value: revision), includeReservedLinks: true, today: today)
    }

    private func checkPaybackRevision(_ group: PaybackGroup) throws {
        let observer = batchObserver()
        guard let revision = group.revision, revision.ledger == observer.id, revision.value == observer.value
        else { throw BatchChangeError.changed }
    }

    /// Both preview and save resolve current candidates on the ledger executor. Never trust rests from the screen.
    func planPaybacks(group: PaybackGroup, others: Set<String>, engine: AresiumEngine, catalog: CategoryCatalog,
                      today: String, preferences: DashboardPreferences) async throws -> PaybackPlan {
        try checkPaybackRevision(group)
        let candidates = try await paybackCandidates(engine: engine, catalog: catalog, today: today,
                                                     preferences: preferences, names: false)
        try checkPaybackRevision(group)
        let selected = candidates.filter { group.ids.contains($0.transaction.id) && $0.state.rest > 0 }
        let picked = candidates.filter { others.contains($0.transaction.id) && $0.state.rest > 0 }
        guard selected.count == group.ids.count, picked.count == others.count,
              selected.allSatisfy({ $0.state.direction == group.direction }) else { throw PaybackError.invalidPayment }
        let current = PaybackGroup(direction: group.direction, payments: selected, skipped: group.skipped,
                                   totalRest: group.totalRest, revision: group.revision)
        return try PaybackPlan(group: current, others: picked)
    }

    /// One save and one snapshot undo for every new or raised pair. No suspension between the last revision check
    /// and save, so an import, category change or another link cannot interleave with applying this plan.
    func changePaybacks(group: PaybackGroup, others: Set<String>, engine: AresiumEngine, catalog: CategoryCatalog,
                        today: String, preferences: DashboardPreferences) async throws -> PaybackLedgerResult {
        let plan = try await planPaybacks(group: group, others: others, engine: engine, catalog: catalog,
                                          today: today, preferences: preferences)
        try checkPaybackRevision(group)
        guard plan.hasLinks else { throw PaybackError.invalidPayment }
        let observer = batchObserver(), before = try batchSnapshot()
        var proposed = before
        let indices = Dictionary(uniqueKeysWithValues: proposed.payments.indices.map { (proposed.payments[$0].id, $0) })
        let payers = Set(plan.links.map(\.from))
        for link in plan.links {
            guard let position = indices[link.from], let cents = Paybacks.cents(link.totalAmount)
            else { throw PaybackError.invalidPayment }
            var links = proposed.payments[position].paysBack ?? []
            let value = LedgerPayback(payment: link.to, amount: Paybacks.stored(cents))
            if let index = links.firstIndex(where: { $0.payment == link.to }) { links[index] = value }
            else { links.append(value) }
            proposed.payments[position].paysBack = links
        }
        try await validatePaybackGraph(proposed, engine: engine, catalog: catalog, today: today)
        try checkPaybackRevision(group)
        do {
            for id in payers {
                guard let payment = try storedPayment(id), let position = indices[id] else { throw PaybackError.invalidPayment }
                payment.paysBack = proposed.payments[position].paysBack
            }
            try saveChanges()
        } catch { modelContext.rollback(); throw error }
        return PaybackLedgerResult(plan: plan, undo: BatchLedgerUndo(ledger: observer.id, revision: observer.value,
                                                                    before: before, after: try batchSnapshot()))
    }
}
