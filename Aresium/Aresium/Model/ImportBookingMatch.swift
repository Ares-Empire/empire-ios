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
    enum Strength: CaseIterable { case referenceOrBalance, iban, textOrName }

    private static var referenceLabels: Regex<(Substring, Substring)> {
        /\b(EREF|MREF|CRED|IBAN|BIC|ABWA|SVWZ):/.ignoresCase()
    }
    let references: Set<String>
    let balance: Decimal?
    let iban: String
    let name: String
    let text: String

    init(text: String, name: String?, iban: String?, balance: String?, raw: JSONValue?) {
        let labels = Array(text.matches(of: Self.referenceLabels))
        var references = Self.camtReferences(in: raw)
        for (index, label) in labels.enumerated() where label.1.uppercased() == "EREF" {
            let end = index + 1 < labels.count ? labels[index + 1].range.lowerBound : text.endIndex
            if let value = Self.reference(String(text[label.range.upperBound..<end])) { references.insert(value) }
        }
        self.references = references
        self.balance = balance.flatMap { Decimal(string: $0, locale: Locale(identifier: "en_US_POSIX")) }
        self.iban = (iban ?? "").filter { !$0.isWhitespace }.uppercased()
        self.name = Self.fold(name ?? "")
        // Reference segments extend to the next label, or to the end of the field.
        self.text = Self.fold(String(text[..<(labels.first?.range.lowerBound ?? text.endIndex)]))
    }

    func strength(with other: Self) -> Strength? {
        let sameName = Self.contains(name, other.name)
        if !iban.isEmpty, !other.iban.isEmpty, iban != other.iban { return nil }
        if !name.isEmpty, !other.name.isEmpty, !sameName { return nil }
        if !references.isDisjoint(with: other.references) || (balance != nil && balance == other.balance) {
            return .referenceOrBalance
        }
        if !iban.isEmpty, iban == other.iban { return .iban }
        if sameName || (min(text.count, other.text.count) >= 6 && Self.contains(text, other.text)) { return .textOrName }
        return nil
    }

    private static func contains(_ a: String, _ b: String) -> Bool {
        !a.isEmpty && !b.isEmpty && (a.contains(b) || b.contains(a))
    }

    private static func fold(_ text: String) -> String {
        text.replacingOccurrences(of: "(no description)", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "NOTPROVIDED", with: "", options: .caseInsensitive)
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .filter { $0.isLetter || $0.isNumber }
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
        let refs = values.compactMap { value -> String? in
            if case .string(let text) = value { return reference(text) }
            if case .object(let parts) = value, case .string(let text) = parts["#text"] { return reference(text) }
            return nil
        }
        return Set(refs)
    }
}
