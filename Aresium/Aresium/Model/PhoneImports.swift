import Foundation
import SwiftData

nonisolated struct LedgerImport: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let account: String
    let fileName: String?
    let importedAt: Date
    let earlier: Bool
    let newCount: Int
    let alreadyCount: Int
    let markedCount: Int
}

nonisolated struct ImportListEntry: Equatable, Identifiable, Sendable {
    let record: LedgerImport
    let accountName: String
    let firstDay: String?
    let lastDay: String?
    let openMarks: Int
    var id: UUID { record.id }
}

nonisolated struct ImportMark: Equatable, Identifiable, Sendable {
    struct Candidate: Equatable, Identifiable, Sendable {
        let payment: LedgerPayment
        let record: LedgerImport?
        var id: String { payment.id }
    }
    let payment: LedgerPayment
    let candidates: [Candidate]
    var id: String { payment.id }
}

nonisolated enum FollowUpKind: String, Sendable { case sort, sortAndMatch }

nonisolated struct ImportFollowUp: Sendable {
    let id: UUID
    let importID: UUID?
    let kind: FollowUpKind
    let paymentIDs: [String]
}

nonisolated struct ImportEdit: Equatable {
    let id = UUID()
    let removed: Set<String>
}

nonisolated struct ImportDeletionPlan: Identifiable, Sendable {
    let id: UUID
    let token: LedgerRevision
    let deleted: Set<String>
    let shared: Int
    let categories: Int
    let names: Int
    let joinedReceipts: Int
    let declinedReferences: Int
    let paidFromReferences: Int
    let paybacks: Int
    let fixedCostMarks: Int
    let resorted: Int
}

extension PhoneLedger {
    func add(_ file: BankFile, account: LedgerAccount, fileName: String, attemptID: UUID = UUID(),
             at date: Date = .now) throws -> AddedPayments {
        if let (_, counts) = try recordedImport(attemptID) { return counts }
        let accountID = account.id
        var added = AddedPayments(accountName: account.name)
        guard !file.transactions.isEmpty else { return added }
        let stored = try fetch(FetchDescriptor<StoredPayment>(predicate: #Predicate { $0.account == accountID }))
        let rows = file.transactions.map { txn in
            (key: LedgerPayment.key(account: accountID, source: file.source, externalId: txn.externalId), txn: txn)
        }
        var byKey: [String: StoredPayment] = [:]
        for payment in stored {
            byKey[payment.key] = payment
            for alias in payment.aliasKeys { byKey[alias] = payment }
        }
        let keysInFile = Set(rows.map(\.key))
        let reserved = Set(keysInFile.compactMap { byKey[$0]?.id })
        let bank = file.source == "bank"
        let candidates = Dictionary(grouping: stored.filter { bank && $0.source == "bank" && !reserved.contains($0.id) }) {
            BankBookingGroup(day: $0.bookingDate, amount: $0.amount, currency: $0.currency)
        }
        var groups: [BankBookingGroup: [Int]] = [:]
        var matched: [Int: StoredPayment] = [:]
        var seen = Set<String>()
        var firstRows: [Int] = []
        for (index, row) in rows.enumerated() {
            guard seen.insert(row.key).inserted else { added.already += 1; continue }
            firstRows.append(index)
            if let exact = byKey[row.key] {
                matched[index] = exact
            } else if bank, let group = BankBookingGroup(day: row.txn.day, amount: row.txn.amount, currency: row.txn.currency),
                      candidates[group] != nil {
                groups[group, default: []].append(index)
            }
        }
        var checks: [Int: [String]] = [:]
        for (group, indices) in groups {
            let available = (candidates[group] ?? []).sorted {
                $0.sequence == $1.sequence ? $0.id < $1.id : $0.sequence < $1.sequence
            }
            let details = available.map {
                ImportBookingEvidence(text: $0.text, name: $0.counterparty, iban: $0.counterpartyIban, balance: $0.balance,
                                      raw: try? JSONDecoder().decode(JSONValue.self, from: $0.raw))
            }
            let evidence = indices.map { index in
                let txn = rows[index].txn
                return ImportBookingEvidence(text: txn.description, name: txn.counterparty, iban: txn.counterpartyIban,
                                             balance: txn.balance, raw: txn.raw)
            }
            var used = Set<String>()
            // Resolve stronger evidence first. Within a tier, retain file order and the stored sequence.
            for strength in ImportBookingEvidence.Strength.allCases {
                for (index, row) in zip(indices, evidence) where matched[index] == nil {
                    if let position = available.indices.first(where: {
                        !used.contains(available[$0].id) && row.strength(with: details[$0]) == strength
                    }) {
                        let payment = available[position]
                        matched[index] = payment
                        used.insert(payment.id)
                    }
                }
            }
            let remaining = available.map(\.id).filter { !used.contains($0) }
            if !remaining.isEmpty {
                for index in indices where matched[index] == nil { checks[index] = remaining }
            }
        }

        try withImportSave {
            if let storedAccount = try fetch(FetchDescriptor<StoredAccount>(predicate: #Predicate { $0.id == accountID })).first {
                if storedAccount.iban == nil { storedAccount.iban = account.iban }
                if storedAccount.bank == nil { storedAccount.bank = account.bank }
                added.accountName = storedAccount.name
            } else {
                modelContext.insert(StoredAccount(id: accountID, name: account.name, iban: account.iban,
                                                  bank: account.bank, currency: account.currency))
            }
            var sequence = try lastSequence()
            for index in firstRows {
                let (key, txn) = rows[index]
                if let payment = matched[index] {
                    if byKey[key] == nil { payment.aliasKeys.append(key) }
                    if !payment.importIDs.contains(attemptID) { payment.importIDs.append(attemptID) }
                    added.already += 1
                    continue
                }
                sequence += 1
                let check = checks[index] ?? []
                let payment = LedgerPayment(id: UUID().uuidString, account: accountID, source: file.source,
                                            externalId: txn.externalId, bookingDate: txn.day,
                                            valueDate: txn.valueDate.map { String($0.prefix(10)) }, amount: txn.amount,
                                            currency: txn.currency, text: txn.description, counterparty: txn.counterparty,
                                            counterpartyIban: txn.counterpartyIban, balance: txn.balance, raw: txn.raw,
                                            category: nil, categorySource: .none, extraCategories: [], sequence: sequence,
                                            importIDs: [attemptID], checkAgainst: check)
                modelContext.insert(StoredPayment(payment))
                added.newIDs.append(payment.id)
                if !check.isEmpty { added.marked += 1 }
            }
            added.added = added.newIDs.count
            let record = LedgerImport(id: attemptID, account: accountID, fileName: fileName, importedAt: date,
                                      earlier: false, newCount: added.added, alreadyCount: added.already, markedCount: added.marked)
            modelContext.insert(StoredImport(record))
            modelContext.insert(StoredFollowUp(importID: attemptID, paymentIDs: added.newIDs, at: date))
        }
        return added
    }

    func recordedImport(_ attemptID: UUID) throws -> (LedgerImport, AddedPayments)? {
        if try fetch(FetchDescriptor<StoredDeletedImport>(predicate: #Predicate { $0.id == attemptID })).first != nil {
            throw LedgerError.importDeleted
        }
        guard let record = try fetch(FetchDescriptor<StoredImport>(predicate: #Predicate { $0.id == attemptID })).first
        else { return nil }
        let due = try fetch(FetchDescriptor<StoredFollowUp>(predicate: #Predicate { $0.importID == attemptID }))
        let newIDs = due.first?.paymentIDs ?? []
        let name = try account(record.account)?.name ?? record.account
        return (record.value, AddedPayments(newIDs: newIDs, already: record.alreadyCount, accountName: name,
                                           added: record.newCount, marked: record.markedCount))
    }

    func importRecords() throws -> [LedgerImport] {
        try fetch(FetchDescriptor<StoredImport>(sortBy: [SortDescriptor(\.importedAt, order: .reverse)]))
            .map(\.value)
    }

    func importList() throws -> [ImportListEntry] {
        let records = try importRecords()
        let names = Dictionary(uniqueKeysWithValues: try accounts().map { ($0.id, $0.name) })
        let stored = try fetch(FetchDescriptor<StoredPayment>(sortBy: [SortDescriptor(\.bookingDate)]))
        var bookings: [UUID: [StoredPayment]] = [:]
        for payment in stored {
            for id in payment.importIDs { bookings[id, default: []].append(payment) }
        }
        return (records.filter { !$0.earlier } + records.filter(\.earlier)).map { record in
            let payments = bookings[record.id] ?? []
            return ImportListEntry(record: record, accountName: names[record.account] ?? record.account,
                                   firstDay: payments.first?.bookingDate, lastDay: payments.last?.bookingDate,
                                   openMarks: payments.count { !$0.checkAgainst.isEmpty })
        }
    }

    func importMarks(in importID: UUID? = nil) throws -> [ImportMark] {
        let records = Dictionary(uniqueKeysWithValues: try importRecords().map { ($0.id, $0) })
        let stored = try fetch(FetchDescriptor<StoredPayment>(sortBy: [SortDescriptor(\.sequence)]))
        let byID = Dictionary(uniqueKeysWithValues: stored.map { ($0.id, $0) })
        return stored.compactMap { payment in
            guard !payment.checkAgainst.isEmpty, importID.map(payment.importIDs.contains) ?? true else { return nil }
            let candidates = payment.checkAgainst.compactMap { id -> ImportMark.Candidate? in
                guard let candidate = byID[id] else { return nil }
                let record = candidate.importIDs.first.flatMap { records[$0] }
                return ImportMark.Candidate(payment: Self.value(candidate), record: record)
            }
            guard !candidates.isEmpty else { return nil }
            return ImportMark(payment: Self.value(payment), candidates: candidates)
        }
    }

    /// Called inside restore's transaction and on open for a migrated store.
    func assignEarlierImports() throws {
        let withoutImports = try fetch(FetchDescriptor<StoredPayment>()).filter { $0.importIDs.isEmpty }
        guard !withoutImports.isEmpty else { return }
        let earlier = Dictionary(try importRecords().filter(\.earlier).map { ($0.account, $0.id) },
                                 uniquingKeysWith: { first, _ in first })
        for (account, payments) in Dictionary(grouping: withoutImports, by: \.account) {
            let id: UUID
            if let existing = earlier[account] {
                id = existing
            } else {
                id = UUID()
                modelContext.insert(StoredImport(LedgerImport(id: id, account: account, fileName: nil,
                    importedAt: .distantPast, earlier: true, newCount: payments.count, alreadyCount: 0, markedCount: 0)))
            }
            for payment in payments { payment.importIDs = [id] }
        }
    }

    func prepareEarlierImports() throws {
        try withImportSave { try assignEarlierImports() }
    }

    func pendingImportWork() throws -> [ImportFollowUp] {
        try fetch(FetchDescriptor<StoredFollowUp>(sortBy: [SortDescriptor(\.createdAt)])).compactMap { work in
            guard let kind = FollowUpKind(rawValue: work.kind) else { return nil }
            return ImportFollowUp(id: work.id, importID: work.importID, kind: kind, paymentIDs: work.paymentIDs)
        }
    }

    func finishImportWork(_ ids: Set<UUID>) throws {
        try withImportSave {
            for work in try fetch(FetchDescriptor<StoredFollowUp>()) where ids.contains(work.id) {
                modelContext.delete(work)
            }
        }
    }

    /// Clears a mark or merges into one of its live candidates. A merge never copies personal edits or references.
    func answerImportMark(_ id: String, keeping candidateID: String?) throws -> Set<String> {
        guard let copy = try storedPayment(id), !copy.checkAgainst.isEmpty else { throw LedgerError.notFound }
        guard let candidateID else {
            try withImportSave { copy.checkAgainst = [] }
            return []
        }
        guard copy.checkAgainst.contains(candidateID), candidateID != id,
              let candidate = try storedPayment(candidateID) else { throw LedgerError.notFound }
        let memberships = Set(copy.importIDs)
        guard memberships.isDisjoint(with: candidate.importIDs) else { throw LedgerError.importsSharePayment }
        try withImportSave {
            candidate.importIDs.append(contentsOf: copy.importIDs)
            candidate.aliasKeys.append(contentsOf: [copy.key] + copy.aliasKeys)
            for payment in try fetch(FetchDescriptor<StoredPayment>()) where payment.id != id && !payment.checkAgainst.isEmpty {
                let sameImport = !memberships.isDisjoint(with: payment.importIDs)
                var seen = Set<String>()
                payment.checkAgainst = payment.checkAgainst.compactMap { old in
                    let target = old == id ? candidateID : old
                    guard target != payment.id, !(sameImport && target == candidateID), seen.insert(target).inserted
                    else { return nil }
                    return target
                }
            }
            try removeImportedPayments([id])
            modelContext.insert(StoredFollowUp())
        }
        return [id]
    }

    func deletionPlan(_ id: UUID, engine: AresiumEngine, catalog: CategoryCatalog) async throws -> ImportDeletionPlan {
        guard try fetch(FetchDescriptor<StoredImport>(predicate: #Predicate { $0.id == id })).first != nil
        else { throw LedgerError.importDeleted }
        let token = batchObserver().token
        let stored = try fetch(FetchDescriptor<StoredPayment>())
        let members = stored.filter { $0.importIDs.contains(id) }
        let deletedPayments = members.filter { $0.importIDs.count == 1 }
        let deleted = Set(deletedPayments.map(\.id))
        let receipts = try receipts()
        let paybacks = stored.reduce(0) { count, payment in
            count + (payment.paysBack ?? []).count { deleted.contains(payment.id) || deleted.contains($0.payment) }
        }
        let fixed = try fixedCostMarks().count { deleted.contains($0.anchor) }
        let resorted = try await categoryChanges(excluding: deleted, engine: engine, catalog: catalog)
        guard token == batchObserver().token else { throw BatchChangeError.changed }
        return ImportDeletionPlan(id: id, token: token, deleted: deleted, shared: members.count - deleted.count,
            categories: deletedPayments.count {
                $0.categorySource == CategorySource.manual.rawValue || $0.categorySource == CategorySource.single.rawValue
                    || !$0.extraCategories.isEmpty
            }, names: deletedPayments.count { $0.ownName != nil },
            joinedReceipts: receipts.count { $0.paymentID.map(deleted.contains) ?? false },
            declinedReferences: receipts.reduce(0) { $0 + $1.declined.filter(deleted.contains).count },
            paidFromReferences: receipts.count { $0.paidFrom.map(deleted.contains) ?? false },
            paybacks: paybacks, fixedCostMarks: fixed, resorted: resorted)
    }

    func deleteImport(_ id: UUID, plan: ImportDeletionPlan) throws -> Set<String> {
        guard plan.id == id, plan.token == batchObserver().token else { throw BatchChangeError.changed }
        guard let record = try fetch(FetchDescriptor<StoredImport>(predicate: #Predicate { $0.id == id })).first
        else { throw LedgerError.importDeleted }
        let accountID = record.account
        let payments = try fetch(FetchDescriptor<StoredPayment>(predicate: #Predicate { $0.account == accountID }))
        let members = payments.filter { $0.importIDs.contains(id) }
        let deleted = Set(members.filter { $0.importIDs.count == 1 }.map(\.id))
        guard plan.deleted == deleted else { throw BatchChangeError.changed }
        try withImportSave {
            for payment in members where !deleted.contains(payment.id) { payment.importIDs.removeAll { $0 == id } }
            try removeImportedPayments(deleted)
            modelContext.delete(record)
            if try fetch(FetchDescriptor<StoredDeletedImport>(predicate: #Predicate { $0.id == id })).isEmpty {
                modelContext.insert(StoredDeletedImport(id: id))
            }
            for work in try fetch(FetchDescriptor<StoredFollowUp>(predicate: #Predicate { $0.importID == id })) {
                modelContext.delete(work)
            }
            if payments.allSatisfy({ deleted.contains($0.id) }) {
                let remaining = try fetch(FetchDescriptor<StoredImport>(predicate: #Predicate { $0.account == accountID }))
                if remaining.allSatisfy(\.earlier) {
                    for earlier in remaining { modelContext.delete(earlier) }
                    for account in try fetch(FetchDescriptor<StoredAccount>(predicate: #Predicate { $0.id == accountID })) {
                        modelContext.delete(account)
                    }
                }
            }
            modelContext.insert(StoredFollowUp())
        }
        return deleted
    }

    private func removeImportedPayments(_ ids: Set<String>) throws {
        guard !ids.isEmpty else { return }
        for receipt in try fetch(FetchDescriptor<StoredReceipt>()) {
            if let id = receipt.paymentID, ids.contains(id) { receipt.paymentID = nil }
            if let id = receipt.paidFrom, ids.contains(id) { receipt.paidFrom = nil }
            if receipt.declined.contains(where: ids.contains) { receipt.declined.removeAll(where: ids.contains) }
        }
        for payment in try fetch(FetchDescriptor<StoredPayment>()) {
            if ids.contains(payment.id) {
                modelContext.delete(payment)
            } else {
                if payment.checkAgainst.contains(where: ids.contains) {
                    payment.checkAgainst.removeAll(where: ids.contains)
                }
                if let links = payment.paysBack, links.contains(where: { ids.contains($0.payment) }) {
                    let surviving = links.filter { !ids.contains($0.payment) }
                    payment.paysBack = surviving.isEmpty ? nil : surviving
                }
            }
        }
        for mark in try fetch(FetchDescriptor<StoredFixedCostExclusion>()) where ids.contains(mark.anchor) {
            modelContext.delete(mark)
        }
        for work in try fetch(FetchDescriptor<StoredFollowUp>()) where work.paymentIDs.contains(where: ids.contains) {
            work.paymentIDs.removeAll(where: ids.contains)
        }
    }

    private func withImportSave(_ change: () throws -> Void) throws {
        do {
            try change()
            if modelContext.hasChanges { try saveChanges() }
        } catch {
            modelContext.rollback()
            throw error
        }
    }
}
