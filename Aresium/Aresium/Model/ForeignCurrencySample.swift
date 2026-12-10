#if DEBUG
import Foundation

/// `-sampleForeign` (brief 425's screenshots, with `-samplePhone`): made-up card payments in Swiss francs and US dollars on
/// a made-up second account, imported through the real reader, in the month before the one Current opens on (where
/// `-sampleNotCounted` has its rows too, so `-openMonthPage <YYYY-MM>` shows all three). The phone sample's own files stay
/// as they are (`PhoneSample`).
enum ForeignCurrencySample {
    /// A made-up account (the IBAN's check digits are valid, the account is not real).
    static let iban = "DE45120300000000202053"

    /// A VR Bank file whose rows carry their own currency: CHF 86.40 and CHF 34.10 (CHF 120.50) and USD 23.75.
    static func file(now: Date) -> ImportFile {
        let calendar = ReceiptDay.calendar
        let thisMonth = calendar.date(from: calendar.dateComponents([.year, .month], from: now)) ?? now
        // Current opens on the month before in a month's first days (`CurrentMonth`); this is the one before that.
        let back = calendar.component(.day, from: now) <= CurrentMonth.earlyDays ? 2 : 1
        let month = calendar.date(byAdding: .month, value: -back, to: thisMonth) ?? thisMonth
        func date(_ day: Int) -> String {
            let date = calendar.date(byAdding: .day, value: day - 1, to: month) ?? month
            return ReceiptDay.day(date).split(separator: "-").reversed().joined(separator: ".")
        }
        var lines = ["IBAN Auftragskonto;Buchungstag;Valutadatum;Name Zahlungsbeteiligter;Buchungstext;Verwendungszweck;Betrag;Währung;Soll/Haben;Saldo nach Buchung"]
        for (day, who, text, amount, currency) in [(3, "Fiktiv Bergbahnen AG", "Tageskarte", "86,40", "CHF"),
                                                   (5, "Fiktiv Berghuette", "Mittagessen", "34,10", "CHF"),
                                                   (8, "Fictional Diner", "Card payment", "23,75", "USD")] {
            lines.append("\(iban);\(date(day));\(date(day));\(who);Kartenzahlung;\(text);\(amount);\(currency);S;")
        }
        return ImportFile(name: "Umsaetze-Reisekarte.csv", data: Data((lines.joined(separator: "\n") + "\n").utf8))
    }
}
#endif
