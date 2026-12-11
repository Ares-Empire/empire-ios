#if DEBUG
import Foundation

/// DEBUG `-samplePhone -sampleAccounts <setup>` (brief 426d): the Accounts page's states from made-up files through the
/// real import and engine, on the tour's nine months only (as `-sampleTourOnly`), whose VR Bank file carries its
/// balances. Two more made-up accounts: Fiktivbank (a statement with a made-up IBAN) and PayPal (purchases paid from its
/// balance). `-openAccounts <YYYY-MM>` opens the page.
/// - `known`: every account known: Fiktivbank's and PayPal's files have no balance, so both have one typed today;
/// - `partial`: the same without the typed balances: 1 of 3 known, the graph is the change since the first month;
/// - `break`: Fiktivbank's statements carry balances, but last month's does not add up, so its balance is unknown from
///   then on (2 of 3 known; PayPal typed);
/// - `failure`: the accounts as the engine sends a failure (`reconciliationMismatch`): the page's unavailable state.
/// Two months back every setup has Own transfers out and in, money paid back for a purchase of the month before and a
/// cash entry (the card's "Counted differently"); four months back a fund sold (Savings & investing paid in and out).
@MainActor
enum AccountsSample {
    enum Setup: String { case known, partial, `break`, failure }

    static var setup: Setup? { LaunchArguments.value("-sampleAccounts").flatMap(Setup.init(rawValue:)) }

    /// A made-up test IBAN.
    private static let iban = "DE89370400440532013000"

    /// The files to import with the tour's.
    static func files(_ setup: Setup, now: Date = .now) -> [ImportFile] {
        let calendar = ReceiptDay.calendar
        let today = ReceiptDay.day(now)
        let thisMonth = calendar.date(from: calendar.dateComponents([.year, .month], from: now)) ?? now
        /// A day `back` months ago, nil when it is still to come.
        func day(_ back: Int, _ number: Int) -> String? {
            let month = calendar.date(byAdding: .month, value: -back, to: thisMonth) ?? thisMonth
            let date = ReceiptDay.day(calendar.date(byAdding: .day, value: number - 1, to: month) ?? month)
            return date <= today ? date : nil
        }

        // Fiktivbank: a side job's pay, a fund savings plan, a fund sold four months back, two own transfers two back.
        struct Entry { let day: String; let cents: Int; let party: String; let text: String }
        var entries: [Entry] = []
        for back in (0...8).reversed() {
            if let day = day(back, 3) { entries.append(Entry(day: day, cents: 30_000, party: "Fiktiv Nebenjob", text: "Lohn")) }
            if back == 2, let day = day(back, 6) {
                entries.append(Entry(day: day, cents: -5_000, party: "Eigenes Konto", text: "Umbuchung Notgroschen"))
            }
            if back == 2, let day = day(back, 9) {
                entries.append(Entry(day: day, cents: 35_000, party: "Eigenes Konto", text: "Umbuchung vom Sparbuch"))
            }
            if let day = day(back, 16) {
                entries.append(Entry(day: day, cents: -25_000, party: "Fiktiv Depotbank", text: "Sparplan Fiktivfonds"))
            }
            if back == 4, let day = day(back, 22) {
                entries.append(Entry(day: day, cents: 50_000, party: "Fiktiv Depotbank", text: "Verkauf Fiktivfonds"))
            }
        }
        func camt(_ rows: [Entry], opening: Int?, closing: Int?, from: String?, to: String?, id: String) -> String {
            let amount = { (cents: Int) in String(format: "%d.%02d", abs(cents) / 100, abs(cents) % 100) }
            func balance(_ code: String, _ cents: Int) -> String {
                "<Bal><Tp><CdOrPrtry><Cd>\(code)</Cd></CdOrPrtry></Tp><Amt Ccy=\"EUR\">\(amount(cents))</Amt>"
                    + "<CdtDbtInd>\(cents < 0 ? "DBIT" : "CRDT")</CdtDbtInd></Bal>"
            }
            var body = ""
            if let from, let to { body += "<FrToDt><FrDtTm>\(from)T00:00:00</FrDtTm><ToDtTm>\(to)T23:59:59</ToDtTm></FrToDt>" }
            if let opening { body += balance("OPBD", opening) }
            if let closing { body += balance("CLBD", closing) }
            for (index, row) in rows.enumerated() {
                let party = row.cents < 0 ? "<Cdtr><Nm>\(row.party)</Nm></Cdtr>" : "<Dbtr><Nm>\(row.party)</Nm></Dbtr>"
                body += """
                    <Ntry><Amt Ccy="EUR">\(amount(row.cents))</Amt><CdtDbtInd>\(row.cents < 0 ? "DBIT" : "CRDT")</CdtDbtInd>
                    <BookgDt><Dt>\(row.day)</Dt></BookgDt><AcctSvcrRef>FICTIONAL-426D-\(id)-\(index)</AcctSvcrRef>
                    <NtryDtls><TxDtls><RltdPties>\(party)</RltdPties><RmtInf><Ustrd>\(row.text)</Ustrd></RmtInf></TxDtls></NtryDtls></Ntry>

                    """
            }
            return """
                <?xml version="1.0" encoding="UTF-8"?>
                <Document xmlns="urn:iso:std:iso:20022:tech:xsd:camt.053.001.02"><BkToCstmrStmt><Stmt><Id>FICTIONAL-426D-\(id)</Id>
                <Acct><Id><IBAN>\(iban)</IBAN></Id><Ccy>EUR</Ccy><Svcr><FinInstnId><Nm>Fiktivbank</Nm></FinInstnId></Svcr></Acct>
                \(body)</Stmt></BkToCstmrStmt></Document>
                """
        }
        var files: [ImportFile] = []
        if setup == .break, let lastMonthStart = day(1, 1) {
            // Two statements with balances: the first adds up (an anchor), the second, last month's and this month's,
            // closes €10 below its bookings, so the account breaks from its first day on.
            let before = entries.filter { $0.day < lastMonthStart }, after = entries.filter { $0.day >= lastMonthStart }
            let opening = 200_000
            let middle = before.reduce(opening) { $0 + $1.cents }
            let closing = after.reduce(middle) { $0 + $1.cents } - 1_000
            files.append(ImportFile(name: "Kontoauszug-Fiktivbank-1.xml", data: Data(camt(
                before, opening: opening, closing: middle, from: before.first?.day, to: before.last?.day, id: "A").utf8)))
            files.append(ImportFile(name: "Kontoauszug-Fiktivbank-2.xml", data: Data(camt(
                after, opening: middle, closing: closing, from: lastMonthStart, to: today, id: "B").utf8)))
        } else {
            files.append(ImportFile(name: "Kontoauszug-Fiktivbank.xml", data: Data(camt(
                entries, opening: nil, closing: nil, from: nil, to: nil, id: "C").utf8)))
        }

        // PayPal: two purchases a month paid from its balance and money from a made-up friend; three months back a concert
        // whose half comes back two months back (money paid back, linked in `finish`).
        var paypal = ["Datum,Name,Typ,Währung,Brutto,Netto,Transaktionscode,Auswirkung auf Guthaben,Absender E-Mail-Adresse"]
        func pay(_ date: String?, _ name: String, _ cents: Int, _ code: String) {
            guard let date else { return }
            let parts = date.split(separator: "-")
            let euros = (cents < 0 ? "-" : "") + String(format: "%d,%02d", abs(cents) / 100, abs(cents) % 100)
            paypal.append("\(parts[2]).\(parts[1]).\(parts[0]),\(name),Allgemeine Zahlung,EUR,\"\(euros)\",\"\(euros)\","
                          + "FICTIONAL-426D-\(code),\(cents < 0 ? "Debit" : "Credit"),")
        }
        for back in (0...8).reversed() {
            pay(day(back, 2), "Erika Fiktiv", 4_000, "IN-\(back)")
            pay(day(back, 8), "Fiktiv Buchladen", -(1_490 + back * 110), "BOOK-\(back)")
            pay(day(back, 20), "Fiktiv Spieleladen", -999, "GAME-\(back)")
            if back == 3 { pay(day(back, 14), concertShop, -8_400, "CONCERT") }
            if back == 2 { pay(day(back, 4), concertFriend, 4_200, "HALF") }
        }
        files.append(ImportFile(name: "PayPal-Aktivitaeten.csv", data: Data((paypal.joined(separator: "\n") + "\n").utf8)))
        return files
    }

    private static let concertShop = "Fiktiv Konzertkasse"
    private static let concertFriend = "Max Fiktiv"

    /// After the import: the transfers' categories by hand, the concert's half linked as paid back, a cash entry, the
    /// typed balances; `failure` makes the backend send the accounts as a failure.
    static func finish(_ setup: Setup, _ backend: PhoneBackend, now: Date = .now) async throws {
        let ledger = backend.ledger
        let payments = try await ledger.allStoredPayments()
        for payment in payments {
            if payment.text.contains("Sparplan Fiktivfonds") || payment.text.contains("Verkauf Fiktivfonds") {
                try await ledger.setCategory(payment.id, category: CategoryCatalog.savings, source: .manual)
            } else if payment.text.contains("Umbuchung Notgroschen") || payment.text.contains("Umbuchung vom Sparbuch") {
                try await ledger.setCategory(payment.id, category: CategoryCatalog.ownTransfers, source: .manual)
            }
        }
        try await backend.refresh()
        if let concert = payments.first(where: { $0.counterparty == concertShop }),
           let half = payments.first(where: { $0.counterparty == concertFriend }) {
            _ = try await backend.setPayback(from: half.id, to: concert.id, amount: 42)
        }
        let calendar = ReceiptDay.calendar
        let thisMonth = calendar.date(from: calendar.dateComponents([.year, .month], from: now)) ?? now
        if let month = calendar.date(byAdding: .month, value: -2, to: thisMonth),
           let day = calendar.date(byAdding: .day, value: 4, to: month) {
            _ = try await backend.addCashEntry(CashEntryDraft(direction: .out, amount: 60, date: ReceiptDay.day(day),
                                                              what: "Fiktiv Flohmarkt"))
        }
        let today = ReceiptDay.day(now)
        let fiktivbank = payments.first { $0.text.contains("Sparplan Fiktivfonds") }?.account
        let paypal = payments.first { $0.counterparty == "Fiktiv Spieleladen" }?.account
        var typed: [(String?, Int)] = []
        switch setup {
        case .known: typed = [(fiktivbank, 186_000), (paypal, 6_200)]
        case .break: typed = [(paypal, 6_200)]
        case .partial, .failure: break
        }
        for case let (account?, cents) in typed {
            let token = await ledger.batchObserver().token
            _ = try await backend.setTypedBalance(TypedBalance(day: today, cents: cents), accountID: account, matching: token)
        }
        if setup == .failure { backend.accountsFailure = failure(today: today) }
        try await backend.refresh()
    }

    /// The accounts as the engine sends a failure (`accountsError`): the code, no months, no balances.
    static func failure(today: String) -> AccountsProjection? {
        let month = String(today.prefix(7))
        let json = """
            {"error":{"code":"reconciliationMismatch","monthKey":"\(month)"},
             "latest":{"asOf":"\(today)","knownCount":0,"accountCount":0,"totalCents":null,"rows":[]},
             "months":{},"absolutePoints":[],"changePoints":[],"transfersByMonth":{}}
            """
        return try? JSONDecoder().decode(AccountsProjection.self, from: Data(json.utf8))
    }
}
#endif
