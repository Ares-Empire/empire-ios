import Foundation

/// The existing bank fallback's day cut and decimal rounding, within one account.
nonisolated struct BankBookingGroup: Hashable {
    let day: String
    let cents: Decimal
    let currency: String

    init?(day: String, amount: String, currency: String) {
        guard let value = Decimal(string: amount, locale: Locale(identifier: "en_US_POSIX")) else { return nil }
        var scaled = value * 100
        var rounded = Decimal()
        NSDecimalRound(&rounded, &scaled, 0, .plain)
        self.day = String(day.prefix(10))
        self.cents = rounded
        self.currency = currency
    }
}

nonisolated struct ImportBookingEvidence {
    enum Strength { case strong, supporting }
    enum Field: CaseIterable, Hashable, Sendable {
        case day, amount, counterparty, iban, reference, balance, text
    }

    private static var referenceLabels: Regex<(Substring, Substring)> {
        /\b(EREF|MREF|CRED|IBAN|BIC|ABWA|SVWZ):/.ignoresCase()
    }
    let references: Set<String>
    let iban: String
    let name: [String]
    let text: [String]
    private let balances: Set<Decimal>
    private let unattributed: Set<Decimal>
    private var all: Set<Decimal> { balances.union(unattributed) }
    var shownBalances: [Decimal] { all.sorted() }
    private let textLength: Int

    private static func isTableField(_ value: JSONValue) -> Bool {
        if case .string = value { return true }
        return false
    }

    init(text: String, name: String?, iban: String?, bankBalance: String?, raw: JSONValue?) {
        let balance = bankBalance.flatMap { Decimal(string: $0, locale: Locale(identifier: "en_US_POSIX")) }
        self.init(text: text, name: name, iban: iban, balances: Set(balance.map { [$0] } ?? []), raw: raw)
    }

    private init(text: String, name: String?, iban: String?, balances: Set<Decimal>,
                 unattributed: Set<Decimal> = [], raw: JSONValue?) {
        let labels = Array(text.matches(of: Self.referenceLabels))
        var references = Self.camtReferences(in: raw)
        for (index, label) in labels.enumerated() where label.1.uppercased() == "EREF" {
            let end = index + 1 < labels.count ? labels[index + 1].range.lowerBound : text.endIndex
            if let value = Self.reference(String(text[label.range.upperBound..<end])) { references.insert(value) }
        }
        self.references = references
        self.balances = balances
        self.unattributed = unattributed.subtracting(balances)
        self.iban = (iban ?? "").filter { !$0.isWhitespace }.uppercased()
        self.name = Self.words(name ?? "")
        // Reference segments extend to the next label, or to the end of the field.
        self.text = Self.words(String(text[..<(labels.first?.range.lowerBound ?? text.endIndex)]))
        textLength = self.text.reduce(0) { $0 + $1.count }
    }

    init(_ payment: LedgerPayment) {
        let canonical = payment.bankBalance ?? Self.bankGivenBalance(payment.balance, raw: payment.raw)
        let amount = canonical.flatMap { Decimal(string: $0, locale: Locale(identifier: "en_US_POSIX")) }
        let attributed = (payment.balanceEvidence ?? []).filter { !$0.calculated }
        self.init(text: payment.text, name: payment.counterparty, iban: payment.counterpartyIban,
                  balances: Set(attributed.map { Decimal($0.cents) / 100 }),
                  unattributed: Set(amount.map { [$0] } ?? []), raw: payment.raw)
    }

    static func hasStatementShape(_ raw: JSONValue?) -> Bool {
        guard case .object(let fields) = raw else { return false }
        return fields[":61:"] != nil || (fields["Amt"] != nil && (fields["BookgDt"] != nil || fields["ValDt"] != nil))
    }

    /// The table readers take balances from a column. CAMT and MT940 calculate them from statement totals.
    /// A ZIP reports its first member's format, so use the booking's raw shape when it identifies the reader.
    static func bankGivenBalance(_ balance: String?, raw: JSONValue?, format: String? = nil) -> String? {
        guard let balance else { return nil }
        if case .object(let fields) = raw {
            if fields[":61:"] != nil || (fields["Amt"] != nil && (fields["BookgDt"] != nil || fields["ValDt"] != nil)) {
                return nil
            }
            if !fields.isEmpty && fields.values.allSatisfy(isTableField) {
                return balance
            }
        }
        return format == "csv" ? balance : nil
    }

    func conflicts(with other: Self) -> [Field] {
        var fields: [Field] = []
        if !references.isEmpty, !other.references.isEmpty, references != other.references { fields.append(.reference) }
        if !balances.isEmpty, !other.balances.isEmpty, balances.union(other.balances).count > 1 { fields.append(.balance) }
        if !iban.isEmpty, !other.iban.isEmpty, iban != other.iban { fields.append(.iban) }
        if !name.isEmpty, !other.name.isEmpty, !Self.contains(name, other.name) { fields.append(.counterparty) }
        return fields
    }

    func strength(with other: Self) -> Strength? {
        guard conflicts(with: other).isEmpty, !doubts(other) else { return nil }
        if (!references.isEmpty && references == other.references) || (balances.count == 1 && balances == other.balances)
            || (all.count == 1 && all == other.all) {
            return .strong
        }
        if (!iban.isEmpty && iban == other.iban) || Self.contains(name, other.name)
            || (min(textLength, other.textLength) >= 6 && Self.contains(text, other.text)) { return .supporting }
        return nil
    }

    func doubts(_ other: Self) -> Bool {
        conflicts(with: other).isEmpty && !all.isEmpty && !other.all.isEmpty && all.isDisjoint(with: other.all)
    }

    func differences(from other: Self) -> Set<Field> {
        var fields = Set<Field>()
        if name != other.name { fields.insert(.counterparty) }
        if iban != other.iban { fields.insert(.iban) }
        if references != other.references { fields.insert(.reference) }
        if all != other.all { fields.insert(.balance) }
        if text != other.text { fields.insert(.text) }
        return fields
    }

    private static func contains(_ a: [String], _ b: [String]) -> Bool {
        guard !a.isEmpty, !b.isEmpty else { return false }
        let (long, short) = a.count >= b.count ? (a, b) : (b, a)
        return (0...(long.count - short.count)).contains { start in
            long[start..<(start + short.count)].elementsEqual(short)
        }
    }

    private static func words(_ text: String) -> [String] {
        text.replacingOccurrences(of: "(no description)", with: " ", options: .caseInsensitive)
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .split { !$0.isLetter && !$0.isNumber }
            .filter { $0 != "notprovided" }
            .map(String.init)
    }

    private static func reference(_ text: String) -> String? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty || value.uppercased() == "NOTPROVIDED" ? nil : value
    }

    /// The bundled CAMT reader keeps the entry in raw, including singleton and repeated XML elements.
    private static func camtReferences(in raw: JSONValue?) -> Set<String> {
        guard let raw else { return [] }
        var values = [raw]
        for key in ["NtryDtls", "TxDtls", "Refs", "EndToEndId"] {
            values = values.flatMap { value -> [JSONValue] in
                guard case .object(let fields) = value, let child = fields[key] else { return [] }
                if case .array(let elements) = child { return elements }
                return [child]
            }
        }
        return Set(values.compactMap { value -> String? in
            if case .string(let text) = value { return reference(text) }
            if case .object(let parts) = value, case .string(let text) = parts["#text"] { return reference(text) }
            return nil
        })
    }
}

/// A pair takes a row and a candidate only if both ends have one choice at its evidence level.
nonisolated enum ImportGroupMatch {
    private struct Choices {
        var byRow: [Int: [Int]] = [:]
        var byCandidate: [Int: Int] = [:]

        mutating func add(row: Int, candidate: Int) {
            byRow[row, default: []].append(candidate)
            byCandidate[candidate, default: 0] += 1
        }
    }

    static func pairs(rows: [ImportBookingEvidence], candidates: [ImportBookingEvidence],
                      canPair: (Int, Int) -> Bool) -> [Int: Int] {
        var strong = Choices()
        var supporting = Choices()
        for row in rows.indices {
            for candidate in candidates.indices where canPair(row, candidate) {
                switch rows[row].strength(with: candidates[candidate]) {
                case .strong: strong.add(row: row, candidate: candidate)
                case .supporting: supporting.add(row: row, candidate: candidate)
                case nil: break
                }
            }
        }
        var pairs: [Int: Int] = [:]
        for (row, choices) in strong.byRow where choices.count == 1 && strong.byCandidate[choices[0]] == 1 {
            pairs[row] = choices[0]
        }
        let taken = Set(pairs.values)
        var free = Choices()
        for (row, choices) in supporting.byRow where pairs[row] == nil {
            for candidate in choices where !taken.contains(candidate) { free.add(row: row, candidate: candidate) }
        }
        for (row, choices) in free.byRow where choices.count == 1 && free.byCandidate[choices[0]] == 1 {
            let candidate = choices[0]
            // Tied stronger evidence remains open for review.
            if strong.byRow[row] == nil, strong.byCandidate[candidate] == nil { pairs[row] = candidate }
        }
        return pairs
    }
}
