import Foundation

// Payments in a currency other than the euro (brief 425; the engine marks them since aresium PR 6 with
// `Transaction.uncountedCurrency`). They count in no total and are never converted: bank exports carry no rate, and a
// guessed one would put a wrong number into the totals. Wherever one payment shows its amount it shows it in its own
// currency, and a month's "Not counted" has a row for them (`ForeignCurrencyRow`; the month's rows and their list are in
// `NotCounted.swift`, the look in `Screens/NotCountedScreens.swift`).

/// Amounts in a currency other than the euro, in the app's language.
nonisolated enum ForeignMoney {
    static let euro = "EUR"

    /// A payment's amount as lists and pages write it: euros as ever ("−12.40", `Money.transaction`), any other currency
    /// with its code ("−CHF 120.50" / "−120,50 CHF"). `currency` nil or "EUR": euros.
    static func payment(_ value: Double, currency: String?, language: AppLanguage = .current) -> String {
        guard let currency, currency != euro else { return Money.transaction(value, language: language) }
        return signed(value, code: currency, language: language)
    }

    /// Signed as a payment: "−CHF 120.50", "+USD 15.00" / "−120,50 CHF", "+15,00 USD".
    static func signed(_ value: Double, code: String, language: AppLanguage = .current) -> String {
        (value < 0 ? "−" : "+") + amount(abs(value), code: code, language: language)
    }

    /// "CHF 120.50" / "120,50 CHF": the currency's ISO code where the language puts it (`FormatStyle.Currency`), never a
    /// symbol, which says nothing about which dollar in German ("15,00 $"). A code Foundation does not know ("XYZ") is
    /// written the same way; text that is no code is kept as it came, after the number, and a payment without any code
    /// gets "¤", the sign for a currency not given.
    static func amount(_ value: Double, code: String, language: AppLanguage = .current) -> String {
        let code = key(code)
        if isCode(code) {
            return value.formatted(.currency(code: code).presentation(.isoCode).locale(language.locale))
        }
        return value.formatted(.number.precision(.fractionLength(2)).locale(language.locale)) + after(code)
    }

    /// A sum (`ForeignCurrencyRow.Sum`), written as `amount` writes one payment's.
    static func amount(_ value: Decimal, code: String, language: AppLanguage = .current) -> String {
        let code = key(code)
        if isCode(code) {
            return value.formatted(.currency(code: code).presentation(.isoCode).locale(language.locale))
        }
        return value.formatted(.number.precision(.fractionLength(2)).locale(language.locale)) + after(code)
    }

    /// A payment's amount as the decimal number it reads as ("3.133"; `Decimal(Double)` gives 3.1329999…), so a sum adds
    /// exactly and keeps every minor digit its currency has. An amount a `Decimal` cannot read (from about 10^128 up, or
    /// not zero but under 10^-128; no bank writes either) is NaN, so its currency's sum reads "NaN": never a crash.
    static func decimal(_ value: Double) -> Decimal {
        Decimal(string: value.description, locale: Locale(identifier: "en_US_POSIX")) ?? .nan
    }

    /// After text that is no code: the text, or "¤", the sign for a currency not given.
    private static func after(_ code: String) -> String { "\u{a0}" + (code.isEmpty ? "¤" : code) }

    /// The code a payment's currency is counted under: trimmed, and in capitals when it is three letters ("chf" is CHF).
    static func key(_ code: String) -> String {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        return isCode(trimmed) ? trimmed.uppercased() : trimmed
    }

    private static func isCode(_ text: String) -> Bool {
        text.count == 3 && text.allSatisfy { $0.isASCII && $0.isLetter }
    }
}

/// The month's payments not in euros as a row of "Not counted": "Foreign currency", what that means, and the sum of each
/// currency in that currency, never a euro number.
nonisolated struct ForeignCurrencyRow: Equatable {
    /// One currency's payments in the month: what came in minus what went out, added as decimals
    /// (`ForeignMoney.decimal`), so no rounding comes from adding up, every minor digit the currency has stays (the
    /// Bahraini dinar has three, the Chilean UF four), and no amount, however large, can crash the adding.
    struct Sum: Equatable, Identifiable {
        let code: String
        let amount: Decimal
        var id: String { code }

        /// "CHF 120.50" where more went out (or as much), as the section's other numbers; "+CHF 20.00" where more came in.
        func text(language: AppLanguage = .current) -> String {
            let text = ForeignMoney.amount(amount.magnitude, code: code, language: language)
            return amount > 0 ? "+" + text : text
        }
    }

    /// By code, A to Z.
    let sums: [Sum]

    /// nil without a payment not in euros.
    init?(payments: [Transaction]) {
        var amounts: [String: Decimal] = [:]
        for payment in payments {
            guard let mark = payment.uncountedCurrency else { continue }
            amounts[ForeignMoney.key(mark.code), default: 0] += ForeignMoney.decimal(payment.amount)
        }
        guard !amounts.isEmpty else { return nil }
        sums = amounts.keys.sorted().map { Sum(code: $0, amount: amounts[$0]!) }
    }

    /// "Foreign currency" / "Fremdwährung": the row's name, and its list's title.
    static func title(language: AppLanguage = .current) -> String { language.string("Foreign currency") }

    /// "Not in euros, so in no total": the row's line.
    static func caption(language: AppLanguage = .current) -> String { language.string("Not in euros, so in no total") }

    /// The row's tile and its list's header icon: a globe in the quiet grey of Own transfers.
    static func tile(language: AppLanguage = .current) -> Category {
        Category(name: title(language: language), icon: "Globe", color: "#9AA6B8", kind: .transfer)
    }
}

extension Transaction {
    /// A payment not in euros in its month's list (brief 425), where payments of any category stand together: its category,
    /// then its account. "Travel · VR Bank ••2053".
    nonisolated func foreignLine(language: AppLanguage = .current) -> String {
        [CategoryName.shown(categoryName, language: language), accountName].compactMap { $0 }
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }
}
