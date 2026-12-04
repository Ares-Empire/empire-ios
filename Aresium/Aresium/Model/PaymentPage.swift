import Foundation

/// Wording for the stored values shown on a payment’s page.
struct PaymentPage {
    /// The account the payment was booked on: its name, its IBAN in groups of four, and a line on where it came from
    /// when the name does not say so already.
    struct Account: Equatable {
        let name: String?
        let iban: String?
        let note: String?
    }

    /// The booking date written out ("Sunday, 4 October 2026" / "Sonntag, 4. Oktober 2026").
    let date: String
    /// Why the payment is in its category, as one short sentence; nil when there is nothing to say.
    let categoryReason: String?
    let account: Account?
    /// The plain rows under the account: the other party, the payment text, the balance after it, and the value date,
    /// each shown when it has a value.
    let rows: [DetailRow]
    /// The title of the bank's own row (the disclosure), closed by default.
    let originalTitle: String

    init(_ detail: TransactionDetail, language: AppLanguage = .current) {
        let words = PaymentWording.self
        date = words.date(detail.bookingDate, language: language) ?? detail.bookingDate
        categoryReason = detail.categorized ? words.categoryReason(detail.categorySource, language: language) : nil
        let name = words.accountName(detail.account, source: detail.source)
        let iban = words.groupedIBAN(detail.iban)
        let note = words.sourceNote(detail.source, accountName: name, language: language)
        account = name == nil && iban == nil && note == nil ? nil : Account(name: name, iban: iban, note: note)
        originalTitle = words.originalTitle(detail.source, language: language)

        let text = detail.description.trimmingCharacters(in: .whitespacesAndNewlines)
        // The bank's name too (under an own name, brief 44): a payment text that only repeats it says nothing new.
        let repeated = [detail.place, detail.bankName ?? "", detail.counterparty ?? ""].contains {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(text) == .orderedSame
        }
        rows = [
            DetailRow(label: words.otherPartyLabel(amount: detail.amount, language: language),
                      value: detail.counterparty?.trimmingCharacters(in: .whitespacesAndNewlines)),
            DetailRow(label: language.string("Payment text"), value: repeated ? nil : text),
            DetailRow(label: language.string("Balance after"),
                      value: detail.balance.map { Money.precise($0, language: language) }),
            DetailRow(label: language.string("Value date"),
                      value: words.valueDate(detail.valueDate, booked: detail.bookingDate, language: language))
        ].filter { !$0.value.isEmpty }
    }
}

/// The page's words for single stored values, each a pure function of the value and the language.
nonisolated enum PaymentWording {
    /// An unknown or empty source has no explanation.
    static func categoryReason(_ source: String?, language: AppLanguage = .current) -> String? {
        switch source {
        case "structural": language.string("A transfer between your own accounts.")
        case "learned": language.string("Aresium learned this from a change you made.")
        case "starter": language.string("Sorted by Aresium's built-in list.")
        case "receipt": language.string("Sorted by its receipt.")
        case "manual", "single": language.string("You chose this category.")
        default: nil
        }
    }

    /// A stored day (`YYYY-MM-DD`, or a timestamp whose first ten characters are the day) written out in the app's
    /// language: "Sunday, 4 October 2026" / "Sonntag, 4. Oktober 2026". nil when it is not a day.
    static func date(_ value: String?, language: AppLanguage = .current) -> String? {
        guard let day = day(value) else { return nil }
        let calendar = WidgetFormatting.calendar
        return day.formatted(Date.FormatStyle(date: .omitted, time: .omitted, locale: language.locale, calendar: calendar,
                                              timeZone: calendar.timeZone).weekday(.wide).day().month(.wide).year())
    }

    /// The value date, written out, only when it is another day than the booking date (most payments: the same day).
    static func valueDate(_ value: String?, booked: String, language: AppLanguage = .current) -> String? {
        guard let valueDay = day(value), valueDay != day(booked) else { return nil }
        return date(value, language: language)
    }

    /// The other party's row: who got the money ("To") or who sent it ("From").
    static func otherPartyLabel(amount: Double, language: AppLanguage = .current) -> String {
        amount < 0 ? language.string("To") : language.string("From")
    }

    /// An IBAN in groups of four, as banks print it: "DE12 3456 7890 1234 5678 90". nil when there is none.
    static func groupedIBAN(_ iban: String?) -> String? {
        let compact = (iban ?? "").filter { !$0.isWhitespace }.uppercased()
        guard !compact.isEmpty else { return nil }
        return stride(from: 0, to: compact.count, by: 4).map { start in
            let from = compact.index(compact.startIndex, offsetBy: start)
            let to = compact.index(from, offsetBy: 4, limitedBy: compact.endIndex) ?? compact.endIndex
            return String(compact[from..<to])
        }.joined(separator: " ")
    }

    /// The account's name; a PayPal export without one is the PayPal account.
    static func accountName(_ name: String?, source: String) -> String? {
        let name = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !name.isEmpty { return name }
        return source == "paypal" ? "PayPal" : nil
    }

    /// Where the payment came from, said only when it tells something: a payment from a PayPal export on an account whose
    /// name does not say PayPal. A bank's payment, or an unknown source, gives nil (the account row names the account).
    static func sourceNote(_ source: String, accountName: String?, language: AppLanguage = .current) -> String? {
        guard source == "paypal", accountName?.localizedCaseInsensitiveContains("paypal") != true else { return nil }
        return language.string("From your PayPal file")
    }

    /// The title of the bank's own row: the file the payment was read from.
    static func originalTitle(_ source: String, language: AppLanguage = .current) -> String {
        source == "paypal" ? language.string("As in your PayPal file") : language.string("As in your bank's file")
    }

    private static func day(_ value: String?) -> Date? {
        guard let value, value.count >= 10 else { return nil }
        return WidgetFormatting.date(String(value.prefix(10)))
    }
}
