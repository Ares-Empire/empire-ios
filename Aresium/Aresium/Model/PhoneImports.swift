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
    var isLeftOut = false
    var balanceBreakFirstDay: String?
    var balanceBreakLastDay: String?
    var skippedBookedCount: Int?
}

nonisolated struct ImportListEntry: Equatable, Identifiable, Sendable {
    let record: LedgerImport
    let accountName: String
    let firstDay: String?
    let lastDay: String?
    let openMarks: Int
    var memberCount = 0
    var transitionCount = 0
    var token: LedgerRevision? = nil
    var id: UUID { record.id }
}

nonisolated struct ImportMark: Equatable, Identifiable, Sendable {
    struct Candidate: Equatable, Identifiable, Sendable {
        let payment: LedgerPayment
        let record: LedgerImport?
        let differences: Set<ImportBookingEvidence.Field>
        let conflicts: [ImportBookingEvidence.Field]
        var id: String { payment.id }
    }
    let payment: LedgerPayment
    let record: LedgerImport?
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

nonisolated struct ImportPaybackRemoval: Equatable, Sendable {
    let payer: String
    let expense: String
}

nonisolated struct ImportMergePlan: Sendable {
    let copyID: String
    let candidateID: String
    let effects: ImportDeletionPlan
    let reactivation: ImportMergeReactivation?
}

nonisolated struct ImportMergeReactivation: Sendable {
    let payment: LedgerPayment
    let joinedReceipt: LedgerReceipt?
    let paybacks: [ImportPaybackRemoval]
    let paidFromReceipts: [LedgerReceipt]
    let fixedCostMarks: [FixedCostMark]
}

nonisolated struct ImportSortPlan: Sendable {
    var ids: [String] = []
    var results: [SortResult] = []
    var changedCategories: [String: String?] = [:]
    var paybacks: [ImportPaybackRemoval] = []
}

nonisolated struct ImportDeletionPlan: Identifiable, Sendable {
    let id: UUID
    let token: LedgerRevision
    let deleted: Set<String>
    var shared: Int
    let categories: Int
    let names: Int
    let joinedReceipts: Int
    /// The deleted payments some receipt's "None of these" turned down, each counted once.
    let declinedPayments: Int
    let paidFromReferences: Int
    let paybacks: Int
    let fixedCostMarks: Int
    let resorted: Int
    let resortedPaybacks: [ImportPaybackRemoval]
    var retainedCounted: Set<String> = []
    var retainedLeftOut: Set<String> = []
    var newlyLeftOut: Set<String> = []
    var newlyLeftOutRows: [LedgerPayment] = []
    var provisionalReceipts = 0
    var losesTypedBalance = false
    var sort = ImportSortPlan()
}

extension PhoneLedger {
    func add(_ file: BankFile, account: LedgerAccount, fileName: String, attemptID: UUID = UUID(),
             at date: Date = .now) throws -> AddedPayments {
        if let (_, counts) = try recordedImport(attemptID) { return counts }
        let accountID = account.id
        var added = AddedPayments(accountName: account.name, skippedBookedCount: file.skippedBookedCount ?? 0)
        let problems = file.statementProblems ?? []
        guard !file.transactions.isEmpty || !problems.isEmpty else { return added }
        let stored = try fetch(FetchDescriptor<StoredPayment>(predicate: #Predicate { $0.account == accountID }))
        var breakFirstDay: String?, breakLastDay: String?
        if !problems.isEmpty {
            let bookingDays = file.transactions.map(\.day).filter(LedgerExport.isDay)
            let starts = problems.compactMap(\.firstDay).filter(LedgerExport.isDay)
            let ends = problems.compactMap(\.lastDay).filter(LedgerExport.isDay)
            var days = starts + ends + bookingDays
            let first = (starts.count == problems.count ? days.min() : nil) ?? LedgerExport.openBreakStart
            breakFirstDay = first
            if ends.count != problems.count {
                let calendar = ReceiptDay.calendar
                let nextDay = calendar.date(byAdding: .day, value: 1, to: date) ?? date
                days.append(LedgerExport.day(nextDay, calendar: calendar))
            }
            // The open-start sentinel must also form an ordered pair with any supplied end.
            breakLastDay = days.reduce(first) { max($0, $1) }
        }
        let rows = file.transactions.map { txn in
            (key: LedgerPayment.key(account: accountID, source: file.source, externalId: txn.externalId), txn: txn)
        }
        let canonical = Dictionary(uniqueKeysWithValues: stored.map { ($0.key, $0) })
        var aliases: [String: (payment: StoredPayment, imports: [UUID])] = [:]
        for payment in stored {
            for (key, imports) in payment.keyImports where key != payment.key {
                aliases[key] = (payment, imports)
            }
        }
        let byKey = Dictionary(grouping: rows, by: \.key)
        var seen = Set<String>()
        let firstRows = rows.indices.filter { seen.insert(rows[$0].key).inserted }
        added.already = rows.count - firstRows.count

        // Every canonical row reserves its payment before an alternate key can take it.
        var matched: [Int: StoredPayment] = [:]
        var taken = Set<String>()
        for index in firstRows {
            guard let payment = canonical[rows[index].key] else { continue }
            matched[index] = payment
            taken.insert(payment.id)
        }
        let bank = file.source == "bank"
        var collisions: [Int: (payment: StoredPayment, imports: [UUID])] = [:]
        var checks: [Int: [String]] = [:]
        for index in firstRows where matched[index] == nil {
            guard let alias = aliases[rows[index].key] else { continue }
            if taken.insert(alias.payment.id).inserted {
                matched[index] = alias.payment
            } else {
                collisions[index] = alias
            }
        }
        var groups: [BankBookingGroup: [Int]] = [:]
        if bank {
            for index in firstRows where matched[index] == nil {
                let txn = rows[index].txn
                if let group = BankBookingGroup(day: txn.day, amount: txn.amount, currency: txn.currency) {
                    groups[group, default: []].append(index)
                }
            }
        }
        let candidates = Dictionary(grouping: stored.filter { bank && $0.source == "bank" && !taken.contains($0.id) }) {
            BankBookingGroup(day: $0.bookingDate, amount: $0.amount, currency: $0.currency)
        }
        for (group, indices) in groups {
            guard let available = candidates[group] else { continue }
            let details = available.map { ImportBookingEvidence(Self.value($0)) }
            let evidence = indices.map { index in
                let txn = rows[index].txn
                let balance = ImportBookingEvidence.bankGivenBalance(txn.balance, raw: txn.raw, format: file.format)
                return ImportBookingEvidence(text: txn.description, name: txn.counterparty, iban: txn.counterpartyIban,
                                             bankBalance: balance, raw: txn.raw)
            }
            let memberships = available.map { Set($0.importIDs) }
            let inherited = indices.map { Set(collisions[$0]?.imports ?? []) }
            // A repaired row and a candidate already seen separately in an earlier file cannot represent one payment.
            func canPair(_ row: Int, _ candidate: Int) -> Bool {
                inherited[row].isDisjoint(with: memberships[candidate])
            }
            let pairs = ImportGroupMatch.pairs(rows: evidence, candidates: details, canPair: canPair)
            for (row, candidate) in pairs { matched[indices[row]] = available[candidate] }
            let used = Set(pairs.values)
            let remaining = available.indices.filter { !used.contains($0) }.sorted { left, right in
                let a = available[left], b = available[right]
                if a.sequence == b.sequence { return a.id < b.id }
                return a.sequence < b.sequence
            }
            if !remaining.isEmpty {
                for (row, index) in indices.enumerated() where matched[index] == nil {
                    checks[index] = remaining.filter { canPair(row, $0) }.map { available[$0].id }
                }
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
            var movedEvidence: [Int: [ImportBalanceEvidence]] = [:]
            for (index, collision) in collisions {
                let suppliers = Set(collision.imports)
                if !collision.payment.hasMalformedBalanceEvidence {
                    movedEvidence[index] = collision.payment.balanceEvidence.filter { Set($0.suppliers).isSubset(of: suppliers) }
                    collision.payment.balanceEvidence.removeAll { !suppliers.isDisjoint(with: $0.suppliers) }
                }
                collision.payment.keyImports.removeValue(forKey: rows[index].key)
            }
            for index in firstRows {
                let (key, txn) = rows[index]
                let imports = (collisions[index]?.imports ?? []) + [attemptID]
                let bankBalance = bank ? ImportBookingEvidence.bankGivenBalance(txn.balance, raw: txn.raw, format: file.format) : nil
                let existing = matched[index]
                let bookedAmount = existing?.amount ?? txn.amount
                let booked = BankBookingGroup(day: existing?.bookingDate ?? txn.day, amount: bookedAmount,
                                              currency: existing?.currency ?? txn.currency)
                let observed = bank ? byKey[key, default: []].compactMap { row -> ImportBalanceEvidence? in
                    if row.txn.balanceChecked == true, ImportBookingEvidence.hasStatementShape(row.txn.raw),
                       let balance = row.txn.balance, let cents = ImportBalanceEvidence.exactCents(balance) {
                        let locale = Locale(identifier: "en_US_POSIX")
                        guard let booked, BankBookingGroup(day: row.txn.day, amount: row.txn.amount,
                                                           currency: row.txn.currency) == booked,
                              Decimal(string: row.txn.amount, locale: locale) == Decimal(string: bookedAmount, locale: locale)
                        else { return nil }
                        return ImportBalanceEvidence(cents: cents, suppliers: [attemptID], calculated: true)
                    }
                    let amount = ImportBookingEvidence.bankGivenBalance(row.txn.balance, raw: row.txn.raw, format: file.format)
                    return ImportBalanceEvidence.legacy(amount, suppliers: [attemptID])
                } : []
                var seenEvidence = Set<ImportBalanceEvidence>()
                let evidence = ((movedEvidence[index] ?? []) + observed).filter { seenEvidence.insert($0).inserted }
                if let payment = existing {
                    if !payment.hasMalformedBalanceEvidence { payment.balanceEvidence += evidence }
                    payment.keyImports[key, default: []].append(contentsOf: imports)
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
                                            checkAgainst: check, keyImports: [key: imports],
                                            bankBalance: bankBalance, balanceEvidence: evidence)
                modelContext.insert(StoredPayment(payment))
                added.newIDs.append(payment.id)
                if !check.isEmpty { added.marked += 1 }
            }
            added.added = added.newIDs.count
            let record = LedgerImport(id: attemptID, account: accountID, fileName: fileName, importedAt: date,
                                      earlier: false, newCount: added.added, alreadyCount: added.already, markedCount: added.marked,
                                      balanceBreakFirstDay: breakFirstDay, balanceBreakLastDay: breakLastDay,
                                      skippedBookedCount: file.skippedBookedCount)
            modelContext.insert(StoredImport(record))
            if !rows.isEmpty {
                modelContext.insert(StoredFollowUp(importID: attemptID, paymentIDs: added.newIDs, at: date))
            }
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
                                           added: record.newCount, marked: record.markedCount,
                                           skippedBookedCount: record.skippedBookedCount ?? 0))
    }

    func sortedImportPaymentIDs() throws -> Set<String> {
        Set(try fetch(FetchDescriptor<StoredPayment>(predicate: #Predicate { $0.category != nil })).map(\.id))
    }

    func importRecords() throws -> [LedgerImport] {
        try fetch(FetchDescriptor<StoredImport>(sortBy: [SortDescriptor(\.importedAt, order: .reverse)]))
            .map(\.value)
    }

    @discardableResult
    func setImportLeftOut(_ id: UUID, to leftOut: Bool, token: LedgerRevision? = nil) throws -> Bool {
        if let token, token != batchObserver().token { throw BatchChangeError.changed }
        guard let record = try fetch(FetchDescriptor<StoredImport>(predicate: #Predicate { $0.id == id })).first
        else { throw LedgerError.importDeleted }
        guard record.isLeftOut != leftOut else { return false }
        try withImportSave(affectsAdmission: true) { record.isLeftOut = leftOut }
        return true
    }

    func importHistory() throws -> (entries: [ImportListEntry], malformedCount: Int, malformedBalanceCount: Int) {
        (try importList(), try countedPayments().malformedIDs.count, try malformedBalanceCount())
    }

    func importList() throws -> [ImportListEntry] {
        let records = try importRecords()
        let admission = PaymentAdmission(records)
        let token = batchObserver().token
        let names = Dictionary(uniqueKeysWithValues: try accounts().map { ($0.id, $0.name) })
        var bookings: [UUID: [(LedgerPayment, Set<UUID>)]] = [:]
        for payment in try allStoredPayments() {
            guard let membership = admission.membership(payment) else { continue }
            for id in membership { bookings[id, default: []].append((payment, membership)) }
        }
        return (records.filter { !$0.earlier } + records.filter(\.earlier)).map { record in
            let rows = bookings[record.id] ?? []
            let days = rows.map { $0.0.bookingDate }
            let transitions = rows.count { _, membership in
                admission.includes(membership) != admission.includes(membership, updating: record.id,
                                                                       leftOut: !record.isLeftOut)
            }
            return ImportListEntry(record: record, accountName: names[record.account] ?? record.account,
                firstDay: days.min(), lastDay: days.max(), openMarks: rows.count { !($0.0.checkAgainst ?? []).isEmpty },
                memberCount: rows.count, transitionCount: transitions, token: token)
        }
    }

    func importMarks(in importID: UUID? = nil) throws -> [ImportMark] {
        let records = Dictionary(uniqueKeysWithValues: try importRecords().map { ($0.id, $0) })
        let stored = try fetch(FetchDescriptor<StoredPayment>(sortBy: [SortDescriptor(\.sequence)]))
        let byID = Dictionary(uniqueKeysWithValues: stored.map { ($0.id, $0) })
        return stored.compactMap { payment in
            guard !payment.checkAgainst.isEmpty, importID.map(payment.importIDs.contains) ?? true else { return nil }
            let booking = Self.value(payment)
            let evidence = ImportBookingEvidence(booking)
            let candidates = payment.checkAgainst.compactMap { id -> ImportMark.Candidate? in
                guard let candidate = byID[id] else { return nil }
                let other = Self.value(candidate)
                let otherEvidence = ImportBookingEvidence(other)
                var differences = evidence.differences(from: otherEvidence)
                if booking.bookingDate != other.bookingDate { differences.insert(.day) }
                if booking.amountValue != other.amountValue || booking.currency != other.currency { differences.insert(.amount) }
                let record = candidate.importIDs.first.flatMap { records[$0] }
                return ImportMark.Candidate(payment: other, record: record, differences: differences,
                                            conflicts: Self.importMergeConflicts(booking, other, evidence: evidence, otherEvidence: otherEvidence))
            }
            guard !candidates.isEmpty else { return nil }
            return ImportMark(payment: booking, record: payment.importIDs.first.flatMap { records[$0] }, candidates: candidates)
        }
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

    private static func importMergeConflicts(_ payment: LedgerPayment, _ other: LedgerPayment,
                                             evidence: ImportBookingEvidence, otherEvidence: ImportBookingEvidence)
        -> [ImportBookingEvidence.Field] {
        let group = BankBookingGroup(day: payment.bookingDate, amount: payment.amount, currency: payment.currency)
        let otherGroup = BankBookingGroup(day: other.bookingDate, amount: other.amount, currency: other.currency)
        var conflicts = evidence.conflicts(with: otherEvidence)
        if group?.day != otherGroup?.day { conflicts.append(.day) }
        if group?.cents != otherGroup?.cents || group?.currency != otherGroup?.currency { conflicts.append(.amount) }
        return conflicts
    }

    /// Clears a mark or merges into one of its live candidates. A merge never copies personal edits or references.
    func answerImportMark(_ id: String, keeping candidateID: String?, plan: ImportMergePlan? = nil) throws -> Set<String> {
        if let plan {
            guard plan.copyID == id, plan.candidateID == candidateID, plan.effects.token == batchObserver().token
            else { throw BatchChangeError.changed }
        }
        guard let copy = try storedPayment(id), !copy.checkAgainst.isEmpty else { throw LedgerError.notFound }
        guard let candidateID else {
            try withImportSave { copy.checkAgainst = [] }
            return []
        }
        guard copy.checkAgainst.contains(candidateID), candidateID != id,
              let candidate = try storedPayment(candidateID) else { throw LedgerError.notFound }
        let booking = Self.value(copy), other = Self.value(candidate)
        let conflicts = Self.importMergeConflicts(booking, other,
            evidence: ImportBookingEvidence(booking), otherEvidence: ImportBookingEvidence(other))
        guard conflicts.isEmpty else { throw LedgerError.importMatchConflict(conflicts) }
        let memberships = Set(copy.importIDs)
        guard memberships.isDisjoint(with: candidate.importIDs) else { throw LedgerError.importsSharePayment }
        guard let plan else { throw BatchChangeError.changed }
        try withImportSave(affectsAdmission: true) {
            if !candidate.hasMalformedBalanceEvidence { candidate.balanceEvidence += copy.balanceEvidence }
            candidate.keyImports.merge(copy.keyImports) { existing, incoming in existing + incoming }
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
            try applySort(ids: plan.effects.sort.ids, results: plan.effects.sort.results, fresh: [],
                          token: plan.effects.token, saving: false)
        }
        return [id]
    }

    func mergePlan(_ id: String, keeping candidate: String, engine: AresiumEngine,
                   catalog: CategoryCatalog, today: String = LedgerExport.day(.now)) async throws -> ImportMergePlan {
        guard let mark = try importMarks().first(where: { $0.id == id }),
              let target = mark.candidates.first(where: { $0.id == candidate }) else { throw LedgerError.notFound }
        guard target.conflicts.isEmpty else { throw LedgerError.importMatchConflict(target.conflicts) }
        guard let copy = try storedPayment(id), let kept = try storedPayment(candidate),
              Set(copy.importIDs).isDisjoint(with: kept.importIDs) else { throw LedgerError.importsSharePayment }
        let token = batchObserver().token
        let sort = try await deletionSortChanges(excluding: [id], mergingInto: candidate,
                                                  engine: engine, catalog: catalog, today: today)
        guard token == batchObserver().token else { throw BatchChangeError.changed }
        let effects = try removalEffects(id: mark.record?.id ?? UUID(), token: token, deleted: [id], sort: sort)
        let admission = PaymentAdmission(try importRecords())
        let counted = try countedPayments().ids
        var retained = target.payment
        let wasCounted = counted.contains(candidate)
        retained.keyImports?.merge(mark.payment.keyImports ?? [:]) { $0 + $1 }
        var reactivation: ImportMergeReactivation?
        if !wasCounted, let membership = admission.membership(retained), admission.includes(membership) {
            if let category = sort.changedCategories[candidate] { retained.category = category }
            let removedLinks = sort.paybacks
            let relatedPaybacks = try allStoredPayments().flatMap { payer in
                (payer.paysBack ?? []).compactMap { link -> ImportPaybackRemoval? in
                    let other = payer.id == candidate ? link.payment : link.payment == candidate ? payer.id : nil
                    guard let other, other != id, counted.contains(other) else { return nil }
                    let pair = ImportPaybackRemoval(payer: payer.id, expense: link.payment)
                    return removedLinks.contains(pair) ? nil : pair
                }
            }
            reactivation = ImportMergeReactivation(payment: retained,
                joinedReceipt: try receipt(joinedTo: candidate), paybacks: relatedPaybacks,
                paidFromReceipts: try receipts().filter { $0.paidFrom == candidate },
                fixedCostMarks: try fixedCostMarks().filter { $0.anchor == candidate })
        }
        return ImportMergePlan(copyID: id, candidateID: candidate, effects: effects, reactivation: reactivation)
    }

    func deletionPlan(_ id: UUID, engine: AresiumEngine, catalog: CategoryCatalog,
                      today: String = LedgerExport.day(.now)) async throws -> ImportDeletionPlan {
        guard let record = try fetch(FetchDescriptor<StoredImport>(predicate: #Predicate { $0.id == id })).first
        else { throw LedgerError.importDeleted }
        let accountID = record.account
        let admission = PaymentAdmission(try importRecords())
        let counted = try countedPayments().ids
        let token = batchObserver().token
        let stored = try fetch(FetchDescriptor<StoredPayment>())
        let members = stored.filter { $0.importIDs.contains(id) }
        let deletedPayments = members.filter { $0.importIDs.count == 1 }
        let deleted = Set(deletedPayments.map(\.id))
        let sort = try await deletionSortChanges(excluding: deleted, removingImport: id, engine: engine, catalog: catalog, today: today)
        guard token == batchObserver().token else { throw BatchChangeError.changed }
        let retained = members.filter { !deleted.contains($0.id) }
        let retainedCounted = Set(retained.compactMap { payment -> String? in
            guard let membership = admission.membership(Self.value(payment)),
                  admission.includes(membership, updating: id, leftOut: true) else { return nil }
            return payment.id
        })
        let retainedLeftOut = Set(retained.map(\.id)).subtracting(retainedCounted)
        let losesAccount = stored.filter { $0.account == accountID }.allSatisfy { deleted.contains($0.id) }
            && admission.records.values.filter { $0.account == accountID && $0.id != id }.allSatisfy(\.earlier)
        var plan = try removalEffects(id: id, token: token, deleted: deleted, sort: sort)
        plan.shared = retained.count
        plan.retainedCounted = retainedCounted
        plan.retainedLeftOut = retainedLeftOut
        plan.newlyLeftOut = retainedLeftOut.intersection(counted)
        plan.newlyLeftOutRows = retained.filter { plan.newlyLeftOut.contains($0.id) }.map(Self.value)
            .sorted { ($0.bookingDate, $0.id) < ($1.bookingDate, $1.id) }
        plan.losesTypedBalance = losesAccount ? try account(accountID)?.typedBalance != nil : false
        return plan
    }

    private func removalEffects(id: UUID, token: LedgerRevision, deleted: Set<String>,
                                sort: ImportSortPlan) throws -> ImportDeletionPlan {
        let stored = try allStoredPayments()
        let removed = stored.filter { deleted.contains($0.id) }
        let receipts = try receipts()
        let paybacks = stored.reduce(0) { count, payment in
            count + (payment.paysBack ?? []).count { deleted.contains(payment.id) || deleted.contains($0.payment) }
        }
        return ImportDeletionPlan(id: id, token: token, deleted: deleted, shared: 0,
            categories: removed.count { $0.categorySource == .manual || $0.categorySource == .single || !$0.extraCategories.isEmpty },
            names: removed.count { $0.ownName != nil },
            joinedReceipts: receipts.count { $0.paymentID.map(deleted.contains) ?? false },
            // Each payment once, however many receipts' "None of these" turned it down (review of 426d, #3).
            declinedPayments: Set(receipts.flatMap { $0.declined.filter(deleted.contains) }).count,
            paidFromReferences: receipts.count { $0.paidFrom.map(deleted.contains) ?? false },
            paybacks: paybacks, fixedCostMarks: try fixedCostMarks().count { deleted.contains($0.anchor) },
            resorted: sort.changedCategories.count, resortedPaybacks: sort.paybacks,
            provisionalReceipts: receipts.count { $0.isEuro && ($0.paymentID.map(deleted.contains) ?? false) }, sort: sort)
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
        try withImportSave(affectsAdmission: true) {
            for payment in members where !deleted.contains(payment.id) {
                let remainingKeys = payment.keyImports.compactMapValues { imports in
                    let remaining = imports.filter { $0 != id }
                    return remaining.isEmpty ? nil : remaining
                }
                if !payment.hasMalformedBalanceEvidence { payment.balanceEvidence.removeAll { $0.suppliers.contains(id) } }
                payment.keyImports = remainingKeys
                // Choose a supported primary key without changing the saved payment ID or original row.
                if remainingKeys[payment.key] == nil, let primary = remainingKeys.keys.min() { payment.key = primary }
            }
            let ordered = payments.sorted {
                ($0.bookingDate, $0.sequence, $0.id) < ($1.bookingDate, $1.sequence, $1.id)
            }
            var run: [String: (first: String, last: String)] = [:]
            func saveRun() {
                for (currency, days) in run {
                    modelContext.insert(StoredDeletionGap(DeletionGap(account: accountID, currency: currency,
                                                                     firstDay: days.first, lastDay: days.last)))
                }
                run.removeAll()
            }
            for payment in ordered {
                if deleted.contains(payment.id) {
                    run[payment.currency] = (run[payment.currency]?.first ?? payment.bookingDate, payment.bookingDate)
                } else {
                    saveRun()
                }
            }
            saveRun()
            if let first = record.balanceBreakFirstDay, let last = record.balanceBreakLastDay {
                // Accounts applies statement breaks to its EUR balance line.
                modelContext.insert(StoredDeletionGap(DeletionGap(account: accountID, currency: "EUR",
                                                                 firstDay: first, lastDay: last)))
            }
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
            try applySort(ids: plan.sort.ids, results: plan.sort.results, fresh: [], token: plan.token, saving: false)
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

    private func withImportSave(affectsAdmission: Bool = false, _ change: () throws -> Void) throws {
        do {
            try change()
            if modelContext.hasChanges {
                try saveChanges()
                if affectsAdmission { importAdmissionRevision &+= 1 }
            }
        } catch {
            modelContext.rollback()
            throw error
        }
    }
}
