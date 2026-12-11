import Foundation

/// A hand-made link lives on the payment in. Money has the ledger's decimal-string representation.
nonisolated struct LedgerPayback: Codable, Equatable, Sendable {
    let payment: String
    let amount: String
}

nonisolated enum PaybackDirection: Equatable, Sendable { case moneyIn, moneyOut }

nonisolated struct PaybackState: Equatable, Sendable {
    let direction: PaybackDirection
    /// Positive euros still available, also zero when all of the payment is linked.
    let rest: Double
    var canPayBack: Bool { direction == .moneyIn }
    var canBePaidBack: Bool { direction == .moneyOut }
}

nonisolated enum PaybackFit: String, Codable, Sendable { case whole, half, third, quarter, rest }

nonisolated struct PaybackSuggestion: Identifiable, Sendable {
    let transaction: Transaction
    let state: PaybackState
    let fit: PaybackFit?
    /// Positive euros the proposed link would take, never more than either end's rest.
    let amount: Double
    var id: String { transaction.id }
}

nonisolated struct PaybackCandidate: Sendable {
    let transaction: Transaction
    let state: PaybackState
    /// The same searchable spellings as the name search, including hidden own names.
    let names: [String]
}

nonisolated enum PaybackError: LocalizedError, Equatable {
    case invalidPayment, invalidAmount, payerLimit, expenseLimit, missingLink, unreadableLink

    var errorDescription: String? {
        switch self {
        case .invalidAmount: String(localized: "Type the amount.")
        case .unreadableLink:
            String(localized: "This link touches a payback that couldn't be read. Remove the unreadable link, then try again.")
        default: String(localized: "This change is no longer available.")
        }
    }
}

/// Pure eligibility, ranking and limit checks; the engine alone supplies applied links and counted amounts.
nonisolated enum Paybacks {
    /// Only whole cents, finite and inside JavaScript's exact integer range. The tolerance accepts binary doubles
    /// such as 0.29, without rounding a typed fraction of a cent into a valid amount.
    static func cents(_ amount: Double) -> Int? {
        let scaled = amount * 100
        guard scaled.isFinite, abs(scaled) <= 9_007_199_254_740_991,
              abs(scaled - scaled.rounded()) <= 0.0000001 else { return nil }
        return Int(scaled.rounded())
    }

    /// The euros of a payment already linked, in cents. What is free is read from the links, never from what the
    /// payment counts: while paybacks count as booked (Settings) a linked payment counts its whole amount.
    static func linked(_ row: Transaction) -> Int {
        ((row.amount < 0 ? row.paidBackBy : row.paysBack) ?? []).reduce(0) { $0 + (cents($1.amount) ?? 0) }
    }

    static func stored(_ cents: Int) -> String {
        String(cents / 100) + String(format: ".%02d", abs(cents % 100))
    }

    private static func storedCents(_ link: LedgerPayback) -> Int? {
        guard LedgerExport.isAmount(link.amount), let euros = Double(link.amount),
              let amount = cents(euros), amount > 0 else { return nil }
        return amount
    }

    private static func addingCents(_ amount: Int, to total: Int) -> Int {
        let (sum, overflow) = total.addingReportingOverflow(amount)
        return overflow ? .max : sum
    }

    static func candidates(dashboard: Dashboard, payments: [LedgerPayment], transferIDs: Set<String>,
                           shopNames: [String: String] = [:], countedIDs: Set<String>? = nil,
                           includeReservedLinks: Bool = false) -> [PaybackCandidate] {
        let stored = Dictionary(uniqueKeysWithValues: payments.map { ($0.id, $0) })
        let changed = Set(dashboard.categoryChangedPaymentIds ?? [])
        var reserved: [String: Int] = [:]
        if includeReservedLinks {
            for payment in payments {
                for link in payment.paysBack ?? [] {
                    guard let amount = storedCents(link) else { continue }
                    reserved[payment.id] = addingCents(amount, to: reserved[payment.id, default: 0])
                    reserved[link.payment] = addingCents(amount, to: reserved[link.payment, default: 0])
                }
            }
        }
        let bankNamesByGroup: [String: [String]] = dashboard.nameGroups?.mapValues { group in
            var seen = Set<String>()
            return group.rows.compactMap { stored[$0.id]?.place }.filter { seen.insert($0).inserted }
        } ?? [:]
        // TODO(api): the engine's transaction output has no currency after PayPal conversion folding. Until it
        // exposes that, only stored EUR payments can safely be offered; do not guess euro eligibility from an amount.
        return dashboard.transactions.compactMap { row -> PaybackCandidate? in
            guard countedIDs?.contains(row.id) != false, !changed.contains(row.id),
                  let payment = stored[row.id], payment.currency == "EUR",
                  payment.category.map({ !transferIDs.contains($0) }) ?? true,
                  row.receiptId == nil, row.coveredBy == nil, row.cashWithdrawal != true, row.amount != 0,
                  let original = cents(abs(row.amount)) else { return nil }
            // Bank spellings belong to the shop; a payment-only own name belongs only to that payment.
            let bankNames = row.nameKey.flatMap { bankNamesByGroup[$0] } ?? []
            let names = [row.place, row.bankName, payment.place, payment.ownName, shopNames[row.id]].compactMap { $0 } + bankNames
            return PaybackCandidate(transaction: row,
                                    state: PaybackState(direction: row.amount > 0 ? .moneyIn : .moneyOut,
                                                        rest: Double(max(0, original - (includeReservedLinks ? reserved[row.id, default: 0] : linked(row)))) / 100), names: names)
        }
    }

    static func suggestion(_ candidate: PaybackCandidate, for payment: PaybackCandidate) -> PaybackSuggestion? {
        guard candidate.transaction.id != payment.transaction.id, candidate.state.direction != payment.state.direction,
              candidate.state.rest > 0, payment.state.rest > 0 else { return nil }
        let incoming = payment.state.direction == .moneyIn ? payment : candidate
        let expense = payment.state.direction == .moneyOut ? payment : candidate
        let available = cents(incoming.state.rest)!, rest = cents(expense.state.rest)!
        let original = cents(abs(expense.transaction.amount))!
        let fits: [(PaybackFit, Int)] = [(.whole, original), (.half, Int((Double(original) / 2).rounded())),
                                       (.third, Int((Double(original) / 3).rounded())),
                                       (.quarter, Int((Double(original) / 4).rounded())), (.rest, rest)]
        let fit = fits.first { $0.1 > 0 && $0.1 <= rest && abs(available - $0.1) <= 1 }
        return PaybackSuggestion(transaction: candidate.transaction, state: candidate.state, fit: fit?.0,
                                 amount: Double(min(available, rest, fit?.1 ?? min(available, rest))) / 100)
    }

    static func suggestions(for payment: PaybackCandidate, in candidates: [PaybackCandidate], limit: Int = 8) -> [PaybackSuggestion] {
        guard let day = ReceiptDay.date(payment.transaction.date) else { return [] }
        let calendar = ReceiptDay.calendar
        return candidates.compactMap { candidate -> (PaybackSuggestion, Int)? in
            guard let otherDay = ReceiptDay.date(candidate.transaction.date),
                  let result = suggestion(candidate, for: payment) else { return nil }
            let days = calendar.dateComponents([.day], from: day, to: otherDay).day ?? 0
            let incomingAfterExpense = payment.state.direction == .moneyOut ? days : -days
            guard (-30...120).contains(incomingAfterExpense) else { return nil }
            return (result, abs(days))
        }.sorted {
            if ($0.0.fit != nil) != ($1.0.fit != nil) { return $0.0.fit != nil }
            if $0.1 != $1.1 { return $0.1 < $1.1 }
            if $0.0.transaction.date != $1.0.transaction.date { return $0.0.transaction.date > $1.0.transaction.date }
            return $0.0.id < $1.0.id
        }.prefix(max(0, limit)).map(\.0)
    }

    /// No date window or result cap: a name can find every eligible instalment, also years later.
    static func search(_ query: String, for payment: PaybackCandidate, in candidates: [PaybackCandidate]) -> [PaybackSuggestion] {
        candidates.filter { NameSearch.matches(query, names: $0.names) }
            .compactMap { suggestion($0, for: payment) }
            .sorted { $0.transaction.date == $1.transaction.date ? $0.id < $1.id : $0.transaction.date > $1.transaction.date }
    }

    /// Export integrity before restore: no dangling, repeated, non-cent, wrong-direction or over-limit links.
    static func validateStored(payments: [LedgerPayment], transferIDs: Set<String>,
                               touching: Set<String>? = nil) throws {
        let byID = Dictionary(uniqueKeysWithValues: payments.map { ($0.id, $0) })
        var received: [String: Int] = [:], paid: [String: Int] = [:]
        var checkedPayers: [String: Int] = [:], checkedTargets: [String: Int] = [:]

        for payer in payments where !(payer.paysBack ?? []).isEmpty {
            var targets = Set<String>()
            for link in payer.paysBack ?? [] {
                let amount = storedCents(link)
                if let amount {
                    paid[payer.id] = addingCents(amount, to: paid[payer.id, default: 0])
                    received[link.payment] = addingCents(amount, to: received[link.payment, default: 0])
                }
                if let touching, !touching.contains(payer.id), !touching.contains(link.payment) { continue }
                guard payer.currency == "EUR", payer.amountValue > 0,
                      payer.category.map({ !transferIDs.contains($0) }) ?? true,
                      let available = cents(payer.amountValue) else { throw LedgerError.invalidExport("payback payer") }
                guard let expense = byID[link.payment], expense.currency == "EUR", expense.amountValue < 0,
                      expense.category.map({ !transferIDs.contains($0) }) ?? true,
                      targets.insert(link.payment).inserted, amount != nil,
                      let maximum = cents(-expense.amountValue)
                else { throw LedgerError.invalidExport("payback link") }
                checkedPayers[payer.id] = available
                checkedTargets[expense.id] = maximum
            }
        }
        guard checkedPayers.allSatisfy({ paid[$0.key, default: 0] <= $0.value }),
              checkedTargets.allSatisfy({ received[$0.key, default: 0] <= $0.value })
        else { throw LedgerError.invalidExport("payback link") }
    }
}

extension PhoneBackend {
    static let subtractPaybacksKey = "aresium.subtractPaybacks"

    /// `names: false` leaves out the search's spellings (the state and the suggestions need none, brief 203).
    func paybackCandidates(names: Bool = true) async throws -> [PaybackCandidate] {
        try await ledger.paybackCandidates(engine: engine, catalog: engine.catalog(), today: today(), preferences: dashboardPreferences,
                                           names: names)
    }

    func paybackState(for id: String) async throws -> PaybackState? {
        try await paybackCandidates(names: false).first { $0.transaction.id == id }?.state
    }

    func paybackSuggestions(for id: String) async throws -> [PaybackSuggestion] {
        guard let group = try await paybackGroup(ids: [id]) else { return [] }
        return try await paybackSuggestions(forGroup: group)
    }

    func paybackSearch(_ query: String, for id: String) async throws -> [PaybackSuggestion] {
        guard let group = try await paybackGroup(ids: [id]) else { return [] }
        return try await paybackSearch(query, forGroup: group)
    }

    /// Saves once; the dashboard store publishes the rebuilt dashboard and widget once.
    func setPayback(from: String, to: String, amount: Double) async throws -> BatchUndo {
        let token = try await ledger.changePayback(from: from, to: to, amount: amount, engine: engine,
                                                   catalog: engine.catalog(), today: today(), preferences: dashboardPreferences)
        return BatchUndo(token: token, phone: self)
    }

    func removePayback(from: String, to: String) async throws -> BatchUndo {
        let token = try await ledger.changePayback(from: from, to: to, amount: nil, engine: engine,
                                                   catalog: engine.catalog(), today: today(), preferences: dashboardPreferences)
        return BatchUndo(token: token, phone: self)
    }
}

extension DashboardStore {
    var subtractPaybacks: Bool { phone?.subtractPaybacks ?? true }

    /// Settings must use this call so the dashboard and widget rebuild after the preference changes.
    func setSubtractPaybacks(_ enabled: Bool) async {
        guard let phone, phone.subtractPaybacks != enabled else { return }
        phone.setSubtractPaybacks(enabled)
        await reloadAfterTransactionChange()
    }

    /// Nil or empty for rows outside the bank ledger (receipts, cash entries and covered rows).
    func paybackState(for id: String) async throws -> PaybackState? { try await phone?.paybackState(for: id) }
    func paybackSuggestions(for id: String) async throws -> [PaybackSuggestion] { try await phone?.paybackSuggestions(for: id) ?? [] }
    func paybackSearch(_ query: String, for id: String) async throws -> [PaybackSuggestion] { try await phone?.paybackSearch(query, for: id) ?? [] }

    func setPayback(from: String, to: String, amount: Double) async throws -> BatchUndo {
        guard let phone else { throw BatchChangeError.unavailable }
        let undo = try await phone.setPayback(from: from, to: to, amount: amount)
        undo.afterChange = { [weak self] in await self?.reloadAfterTransactionChange() }
        await reloadAfterTransactionChange()
        return undo
    }

    func removePayback(from: String, to: String) async throws -> BatchUndo {
        guard let phone else { throw BatchChangeError.unavailable }
        let undo = try await phone.removePayback(from: from, to: to)
        undo.afterChange = { [weak self] in await self?.reloadAfterTransactionChange() }
        await reloadAfterTransactionChange()
        return undo
    }
}
