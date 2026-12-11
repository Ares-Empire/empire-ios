import Foundation
import SwiftData
import os

/// The person's choices in Settings that change what the dashboard says.
nonisolated struct DashboardPreferences: Equatable, Sendable {
    var ownNames = true
    /// Linked money paid back comes off spending and income; off, both payments count as the bank booked them.
    var subtractPaybacks = true
}

/// Keep both the work and the lifetime of large payment arrays on the ledger's worker. Merely awaiting a snapshot
/// from the main actor still destroys its payments and raw JSON there after the engine returns.
/// Share one engine result between a payment detail and the dashboard reload following the same change.
/// Every ledger save invalidates it, including a value changed and changed back. Display preferences and the day
/// are part of the key; no saved state or network is involved.
nonisolated struct PhoneDashboardCache {
    let revision: UInt64
    let today: String
    let language: AppLanguage
    let preferences: DashboardPreferences
    let engine: ObjectIdentifier
    let dashboard: Dashboard
}

extension PhoneLedger {
    func sort(engine: AresiumEngine, catalog: CategoryCatalog, fresh: Set<String>, today: String = LedgerExport.day(.now)) async throws -> [String: String?] {
        configurePaybacks(catalog: catalog)
        for _ in 0..<3 {
            try Task.checkCancellation()
            let snapshot = try sortingSnapshot(today: today)
            guard !snapshot.ids.isEmpty else { return [:] }
            let results = try await sortResults(snapshot, catalog: catalog, engine: engine)
            try Task.checkCancellation()
            do {
                return try applySort(ids: snapshot.ids, results: results, fresh: fresh, token: snapshot.token)
            } catch BatchChangeError.changed { continue }
        }
        throw BatchChangeError.changed
    }

    private func sortResults(_ snapshot: SortingSnapshot, catalog: CategoryCatalog, engine: AresiumEngine) async throws
        -> [SortResult] {
        let list = PhoneCategoryList(catalog: catalog, chosen: try chosen())
        let ids = PickerTiming.measure("sort.list") { list.sortingIDs }
        return try await engine.sortPayments(snapshot.payments, categories: ids, learned: snapshot.learned, localPlaces: true, phoneCoverage: snapshot.phoneCoverage)
    }

    func deletionSortChanges(excluding deleted: Set<String>, removingImport: UUID? = nil, mergingInto: String? = nil,
                             engine: AresiumEngine, catalog: CategoryCatalog, today: String = LedgerExport.day(.now)) async throws
        -> ImportSortPlan {
        configurePaybacks(catalog: catalog)
        let snapshot = try sortingSnapshot(excluding: deleted, removingImport: removingImport, mergingInto: mergingInto, today: today)
        guard !snapshot.ids.isEmpty else { return ImportSortPlan() }
        let results = try await sortResults(snapshot, catalog: catalog, engine: engine)
        guard snapshot.token == batchObserver().token else { throw BatchChangeError.changed }
        guard snapshot.ids.count == results.count else { throw EngineError.invalidAnswer("sort results do not match") }
        let remaining = try fetch(FetchDescriptor<StoredPayment>()).filter { !deleted.contains($0.id) }
        let byID = Dictionary(uniqueKeysWithValues: remaining.map { ($0.id, $0) })
        var linked = Set<String>()
        for payment in remaining {
            let links = (payment.paysBack ?? []).filter { !deleted.contains($0.payment) }
            if !links.isEmpty {
                linked.insert(payment.id)
                linked.formUnion(links.map(\.payment))
            }
        }
        var changedCategories: [String: String?] = [:]
        var transfers = Set<String>()
        for (id, result) in zip(snapshot.ids, results) {
            guard let payment = byID[id] else { continue }
            let applies = sortSource(for: payment, result: result, fresh: false, linked: linked) != nil
            let category = applies ? result.categoryId : payment.category
            if payment.category != category { changedCategories.updateValue(category, forKey: id) }
            if let category, transferCategoryIDs.contains(category) { transfers.insert(id) }
        }
        let paybacks = remaining.flatMap { payment in
            let links = (payment.paysBack ?? []).filter { !deleted.contains($0.payment) }
            let kept = Set(Self.paybacksOutsideTransfers(links, from: payment.id, transfers: transfers).map(\.payment))
            return links.filter { !kept.contains($0.payment) }.map {
                ImportPaybackRemoval(payer: payment.id, expense: $0.payment)
            }
        }
        return ImportSortPlan(ids: snapshot.ids, results: results, changedCategories: changedCategories, paybacks: paybacks)
    }

    func categoryCounts(engine: AresiumEngine, catalog: CategoryCatalog, today: String = LedgerExport.day(.now)) async throws -> [String: Int] {
        var counts = try paymentCounts()
        let list = PhoneCategoryList(catalog: catalog, chosen: try chosen())
        let unticked = Set(list.unlistedDefaults)
        if !unticked.isEmpty {
            let fits = try await waitingFits(engine: engine, list: list, today: today)
            PickerTiming.measure("counts.reduce") {
                for id in fits.values where unticked.contains(id) { counts[id, default: 0] += 1 }
            }
        }
        return counts.filter { $0.value > 0 }
    }

    /// Payment id → the category the engine would sort it into if every default category were ticked, for the payments
    /// waiting as Not sorted: one dry run of the sorting, nothing is stored. The picker's numbers and the quick sort's
    /// suggestions are made from it.
    private func waitingFits(engine: AresiumEngine, list: PhoneCategoryList, today: String) async throws -> [String: String] {
        let ids = Set(try countedPayments().rows.filter { $0.category == nil }.map(\.id))
        guard !ids.isEmpty else { return [:] }
        let waiting = try sortingSnapshot(today: today)
        let results = try await engine.sortPayments(waiting.payments, categories: list.sortingIDs + list.unlistedDefaults,
                                                    learned: waiting.learned, localPlaces: true, phoneCoverage: waiting.phoneCoverage)
        guard results.count == waiting.ids.count else { throw EngineError.invalidAnswer("sort results do not match") }
        guard waiting.token == batchObserver().token else { throw BatchChangeError.changed }
        var fits: [String: String] = [:]
        for (id, result) in zip(waiting.ids, results) where ids.contains(id) { fits[id] = result.categoryId }
        return fits
    }

    /// The dry run and the linked payments. A card with either end of a link cannot suggest a transfer.
    func sortingSuggestions(engine: AresiumEngine, catalog: CategoryCatalog, today: String = LedgerExport.day(.now)) async throws
        -> (fits: [String: String], linked: Set<String>) {
        let list = PhoneCategoryList(catalog: catalog, chosen: try chosen())
        let fits = try await waitingFits(engine: engine, list: list, today: today)
        let linked = Self.linkedPayments(try fetch(FetchDescriptor<StoredPayment>()))
        return (fits, linked)
    }

    func dashboard(engine: AresiumEngine, catalog: CategoryCatalog, language: AppLanguage, today: String,
                   preferences: DashboardPreferences = DashboardPreferences()) async throws -> Dashboard {
        let observer = batchObserver(), revision = observer.value
        if let cached = cachedDashboard, cached.revision == revision, cached.today == today,
           cached.language == language, cached.preferences == preferences, cached.engine == ObjectIdentifier(engine) {
            return cached.dashboard
        }
        let list = PhoneCategoryList(catalog: catalog, chosen: try chosen(), language: language)
        let stored = try allStoredPayments()
        let admission = PaymentAdmission(try importRecords())
        let counted = countedPayments(in: stored, admission: admission)
        let accounts = try accounts()
        let context = try enginePhoneLedger(counted: counted, stored: stored, accounts: accounts, admission: admission)
        let receipts = try receipts().filter { $0.paymentID.map(counted.ids.contains) ?? true }
        let snapshot = try await shopSnapshot(engine: engine, counted: counted)
        let payments = snapshot.payments
        let input = PickerTiming.measure("dashboard.input") {
            PhoneDashboard.input(payments: counted.rows, list: list, today: today, receipts: receipts,
                                 subtractPaybacks: preferences.subtractPaybacks, phoneLedger: context)
        }
        var dashboard = try await engine.dashboard(input)
        #if DEBUG
        for ignored in dashboard.paybacksIgnored ?? [] {
            Logger(subsystem: "de.ares-empire.aresium", category: "paybacks")
                .debug("Engine ignored a payback: \(ignored.reason, privacy: .public)")
        }
        #endif
        PickerTiming.measure("names.groups") {
            // First: the names' groups keep copies of the rows.
            PhoneDashboard.addBankDetails(to: &dashboard, payments: payments, accounts: accounts)
            PaymentNames.apply(to: &dashboard, payments: payments, paymentKeys: snapshot.paymentKeys,
                               bankLineIdentities: snapshot.bankLineIdentities, receipts: snapshot.receipts,
                               receiptKeys: snapshot.receiptKeys, rules: snapshot.shops.rules(snapshot.names),
                               identities: snapshot.shops, enabled: preferences.ownNames)
        }
        dashboard.ledgerRevision = counted.token
        dashboard.typedBalanceAccounts = Set(accounts.filter { $0.typedBalance != nil }.map(\.id))
        dashboard.everyImportLeftOut = admission.everyImportLeftOut(stored)
        dashboard.reviewAccounts = Dictionary(grouping: payments.filter { $0.bookingDate <= today }, by: { String($0.bookingDate.prefix(7)) })
            .mapValues { Set($0.map(\.account)) }
        if observer.value == revision {
            cachedDashboard = PhoneDashboardCache(revision: revision, today: today, language: language,
                                                   preferences: preferences, engine: ObjectIdentifier(engine), dashboard: dashboard)
        }
        guard observer.value == revision else { throw BatchChangeError.changed }
        return dashboard
    }
}
