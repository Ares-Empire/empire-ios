import Foundation
import SwiftData

nonisolated struct TypedBalance: Codable, Equatable, Sendable {
    let day: String
    let cents: Int
    var currency = "EUR"

    func validate(today: String? = nil) throws {
        guard currency == "EUR", LedgerExport.isDay(day), today.map({ day <= $0 }) ?? true,
              (-9_007_199_254_740_991...9_007_199_254_740_991).contains(cents)
        else { throw LedgerError.invalidExport("typed balance") }
    }
}

nonisolated struct DeletionGap: Codable, Equatable, Sendable {
    let account: String
    let currency: String
    let firstDay: String
    let lastDay: String
}

/// Every possible supplying file must still count before an ambiguous legacy observation is usable.
nonisolated struct ImportBalanceEvidence: Codable, Hashable, Sendable {
    let cents: Int
    let suppliers: [UUID]
    let calculated: Bool

    init(cents: Int, suppliers: [UUID], calculated: Bool = false) {
        self.cents = cents
        self.suppliers = suppliers
        self.calculated = calculated
    }

    private enum CodingKeys: String, CodingKey { case cents, suppliers, calculated }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        cents = try values.decode(Int.self, forKey: .cents)
        suppliers = try values.decode([UUID].self, forKey: .suppliers)
        calculated = try values.decodeIfPresent(Bool.self, forKey: .calculated) ?? false
    }

    static func exactCents(_ amount: String) -> Int? {
        guard LedgerExport.isAmount(amount) else { return nil }
        let negative = amount.hasPrefix("-")
        let pieces = amount.dropFirst(negative ? 1 : 0).split(separator: ".")
        let fraction = pieces.count == 2 ? pieces[1] : ""
        guard fraction.dropFirst(2).allSatisfy({ $0 == "0" }) else { return nil }
        let digits = String(pieces[0]) + String(fraction.prefix(2)) + String(repeating: "0", count: max(0, 2 - fraction.count))
        guard let cents = Int(digits), cents <= 9_007_199_254_740_991 else { return nil }
        return negative ? -cents : cents
    }

    static func legacy(_ amount: String?, suppliers: [UUID]) -> Self? {
        guard !suppliers.isEmpty, let amount, let cents = exactCents(amount) else { return nil }
        return Self(cents: cents, suppliers: suppliers)
    }
}

/// Import membership validity is independent of whether any of the supplying files counts.
nonisolated struct PaymentAdmission {
    let records: [UUID: LedgerImport]

    init(_ imports: [LedgerImport]) {
        records = Dictionary(uniqueKeysWithValues: imports.map { ($0.id, $0) })
    }

    func membership(_ payment: LedgerPayment) -> Set<UUID>? {
        guard let keys = payment.keyImports, keys[payment.key] != nil else { return nil }
        let prefix = LedgerPayment.key(account: payment.account, source: payment.source, externalId: "")
        var membership = Set<UUID>()
        for (key, suppliers) in keys {
            guard key.hasPrefix(prefix), key.count > prefix.count, !suppliers.isEmpty,
                  suppliers.allSatisfy({ records[$0]?.account == payment.account && membership.insert($0).inserted })
            else { return nil }
        }
        return membership
    }

    /// An Earlier import owning the original key is evidence that the canonical row came from it.
    /// Ordinary V9 files recorded membership only. Even a single unchanged key can have lost a supplier,
    /// and a schema 11 export can erase the tombstone that would reveal that deletion.
    func legacyBalance(_ balance: String?, account: String, originalKey: String, primaryKey: String,
                       suppliers: [UUID]) -> ImportBalanceEvidence? {
        guard originalKey == primaryKey, let earlier = suppliers.first(where: { id in
            records[id]?.earlier == true && records[id]?.account == account
        }) else { return nil }
        return ImportBalanceEvidence.legacy(balance, suppliers: [earlier])
    }

    func includes(_ membership: Set<UUID>, updating id: UUID? = nil, leftOut: Bool = false) -> Bool {
        membership.contains { $0 == id ? !leftOut : records[$0]?.isLeftOut == false }
    }

    /// There is an import that brought these payments, and every such import is left out (brief 426d: Numbers then
    /// offers Imports). Read from the imports' own state, not from the rows the numbers show: a booking after today, a
    /// malformed payment or PayPal's bank funding has no row yet its import still counts (review of 426d, #2).
    func everyImportLeftOut(_ payments: [LedgerPayment]) -> Bool {
        let suppliers = Set(payments.compactMap(membership).joined())
        return !suppliers.isEmpty && suppliers.allSatisfy { records[$0]?.isLeftOut == true }
    }
}

extension PhoneLedger {
    nonisolated struct CountedPayments: Sendable {
        let token: LedgerRevision
        let rows: [LedgerPayment]
        let ids: Set<String>
        let malformedIDs: Set<String>

        fileprivate init(token: LedgerRevision, rows: [LedgerPayment], malformedIDs: Set<String>) {
            self.token = token
            self.rows = rows
            self.ids = Set(rows.map(\.id))
            self.malformedIDs = malformedIDs
        }
    }

    func countedPayments() throws -> CountedPayments {
        try countedPayments(in: allStoredPayments(), admission: PaymentAdmission(importRecords()))
    }

    func countedPayments(in payments: [LedgerPayment], admission: PaymentAdmission) -> CountedPayments {
        var rows: [LedgerPayment] = []
        var malformed = Set<String>()
        for payment in payments {
            guard let membership = admission.membership(payment) else {
                malformed.insert(payment.id)
                continue
            }
            if admission.includes(membership) { rows.append(payment) }
        }
        return CountedPayments(token: batchObserver().token, rows: rows, malformedIDs: malformed)
    }

    func countedPayment(_ id: String) throws -> LedgerPayment? {
        guard let payment = try allStoredPayment(id) else { return nil }
        let admission = PaymentAdmission(try importRecords())
        guard let membership = admission.membership(payment), admission.includes(membership) else { return nil }
        return payment
    }

    func deletionGaps() throws -> [DeletionGap] {
        try fetch(FetchDescriptor<StoredDeletionGap>(sortBy: [
            SortDescriptor(\.account), SortDescriptor(\.currency), SortDescriptor(\.firstDay), SortDescriptor(\.lastDay)
        ])).map(\.value)
    }

    @discardableResult
    func setTypedBalance(_ balance: TypedBalance?, accountID: String, today: String,
                         matching token: LedgerRevision) throws -> Bool {
        guard token == batchObserver().token else { throw BatchChangeError.changed }
        try balance?.validate(today: today)
        guard let account = try fetch(FetchDescriptor<StoredAccount>(predicate: #Predicate { $0.id == accountID })).first
        else { throw LedgerError.notFound }
        guard account.typedBalance != balance || account.hasMalformedTypedBalance else { return false }
        do {
            account.typedBalance = balance
            try saveChanges()
            return true
        } catch {
            modelContext.rollback()
            throw error
        }
    }

    func earlierImportHistory(_ payments: [LedgerPayment]) -> (payments: [LedgerPayment], imports: [LedgerImport]) {
        let groups = Dictionary(grouping: payments, by: \.account)
        let records = groups.keys.sorted().map { account in
            LedgerImport(id: UUID(), account: account, fileName: nil, importedAt: .distantPast, earlier: true,
                         newCount: groups[account, default: []].count, alreadyCount: 0, markedCount: 0)
        }
        let byAccount = Dictionary(uniqueKeysWithValues: records.map { ($0.account, $0.id) })
        let rows = payments.map { payment in
            var payment = payment
            if let id = byAccount[payment.account] {
                payment.keyImports = [payment.key: [id]]
                payment.importIDs = [id]
            }
            return payment
        }
        return (rows, records)
    }

    func transferContext(payments: [LedgerPayment], accounts: [LedgerAccount],
                         transactionIDs: Set<String>) -> [SortingPayment] {
        let ibans = Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, $0.iban) })
        return payments.map { payment in
            // The engine adds raw back from SourcePayment for admitted rows. Omitted rows only travel here.
            var evidence = payment.sorting(accountIban: ibans[payment.account] ?? nil, raw: !transactionIDs.contains(payment.id))
            evidence.id = payment.id
            evidence.paysBack = payment.sourcePaybacks
            return evidence
        }
    }

    func importSpans(payments: [LedgerPayment], admission: PaymentAdmission) -> [EngineImportSpan] {
        var days: [UUID: [String: (String, String)]] = [:]
        for payment in payments {
            guard LedgerExport.isDay(payment.bookingDate), let membership = admission.membership(payment),
                  payment.source == "bank" || payment.source == "paypal" else { continue }
            for id in membership {
                let current = days[id]?[payment.source] ?? (payment.bookingDate, payment.bookingDate)
                days[id, default: [:]][payment.source] = (min(current.0, payment.bookingDate), max(current.1, payment.bookingDate))
            }
        }
        return days.keys.sorted { $0.uuidString < $1.uuidString }.flatMap { id -> [EngineImportSpan] in
            guard let record = admission.records[id], let sources = days[id] else { return [] }
            return sources.keys.sorted().compactMap { source in
                sources[source].map {
                    EngineImportSpan(accountId: record.account, source: source, firstDay: $0.0, lastDay: $0.1,
                                     isIncluded: !record.isLeftOut)
                }
            }
        }
    }

    func enginePhoneLedger(counted: CountedPayments, stored: [LedgerPayment], accounts: [LedgerAccount],
                           admission: PaymentAdmission) throws -> EnginePhoneLedger {
        var observations: [EnginePhoneLedger.Observation] = []
        var breaks = try deletionGaps().filter { $0.currency == "EUR" }.map {
            EnginePhoneLedger.Break(accountId: $0.account, firstDay: $0.firstDay, lastDay: $0.lastDay, reason: .deletedBooking)
        }
        for record in admission.records.values {
            guard let first = record.balanceBreakFirstDay, let last = record.balanceBreakLastDay else { continue }
            breaks.append(.init(accountId: record.account, firstDay: first, lastDay: last, reason: .unreliableStatement))
        }
        var seen = Set<EnginePhoneLedger.Observation>()
        for payment in stored where payment.currency == "EUR" {
            let reason: EnginePhoneLedger.Break.Reason?
            if !counted.ids.contains(payment.id) {
                reason = .leftOutBooking
            } else {
                let evidence = payment.balanceEvidence ?? []
                let suppliers = admission.membership(payment) ?? []
                let usable = evidence.filter {
                    !$0.suppliers.isEmpty && Set($0.suppliers).isSubset(of: suppliers)
                        && $0.suppliers.allSatisfy { admission.records[$0]?.isLeftOut == false }
                }
                for entry in usable {
                    let observation = EnginePhoneLedger.Observation(accountId: payment.account, paymentId: payment.id,
                                                                    day: payment.bookingDate, cents: entry.cents)
                    if seen.insert(observation).inserted { observations.append(observation) }
                }
                let withheld = evidence.contains { observation in !usable.contains { $0.cents == observation.cents } }
                reason = withheld ? .leftOutBalance : nil
            }
            if let reason {
                breaks.append(EnginePhoneLedger.Break(accountId: payment.account, firstDay: payment.bookingDate,
                                                       lastDay: payment.bookingDate, reason: reason))
            }
        }
        return EnginePhoneLedger(importSpans: importSpans(payments: stored, admission: admission),
                                 excludedPaymentIds: stored.filter { !counted.ids.contains($0.id) }.map(\.id),
                                 transferContext: transferContext(payments: stored, accounts: accounts, transactionIDs: counted.ids),
                                 accounts: accounts.map { .init(id: $0.id, typedBalance: $0.typedBalance) },
                                 balanceObservations: observations, balanceBreaks: breaks)
    }

}
