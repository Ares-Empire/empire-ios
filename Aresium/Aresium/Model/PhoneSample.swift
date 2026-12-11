#if DEBUG
import Foundation

/// DEBUG `-samplePhone`: phone mode without a login or network, its store (in a temporary folder) filled through the
/// real import from made-up files: the tour's VR Bank CSV for the last nine months (`TourData`: made-up shops and
/// amounts, so the dashboard is full and current) and the engine's own made-up fixtures (`Preview Content/PhoneSample`).
/// For screenshots and UI checks; `-samplePhoneEmpty` is the first screen.
@MainActor
enum PhoneSample {
    /// The categories the sample person ticked, and one of their own (the tour's).
    static let chosen = TourData.chosen
    static let customName = "Climbing"

    /// A store in a temporary folder of its own (never the phone's real one), filled unless `empty`.
    static func backend(empty: Bool, storage suppliedStorage: PhoneStorage? = nil) async throws -> (backend: PhoneBackend, storage: PhoneStorage) {
        let root = FileManager.default.temporaryDirectory.appending(path: "aresium-sample-phone-" + UUID().uuidString,
                                                                     directoryHint: .isDirectory)
        let storage = suppliedStorage ?? PhoneStorage(root: root)
        let ledger = try await Task.detached { try storage.open() }.value
        let backend = PhoneBackend(ledger: ledger, engine: try await AresiumEngine.bundledForPhone(),
                                   defaults: UserDefaults(suiteName: "aresium.phone.sample")!)
        try await backend.load()
        guard !empty else { return (backend, storage) }
        for id in chosen { try await ledger.choose(id) }
        // `-sampleChooseAll` (brief 70): every default category ticked, so the other side's list is as long as it gets.
        if LaunchArguments.current.contains("-sampleChooseAll"), let catalog = backend.catalog {
            for category in catalog.defaults where !chosen.contains(category.id) { try await ledger.choose(category.id) }
        }
        // Seed the same requested ticks before import too, so screenshot fixtures can change their offers or payments.
        for id in (LaunchArguments.value("-sampleTick") ?? "").split(separator: ",").map(String.init) {
            try await ledger.choose(id)
        }
        try await backend.addCustom(named: customName, side: .spend)
        if let size = LaunchArguments.value("-sampleSize").flatMap(Int.init), size > 0 {
            _ = try await backend.importFiles([sizedFile(size: size)])
            backend.setOwnNames(true)
            return (backend, storage)
        }
        // `-sampleOwn <name,name,…>`: more own categories after Climbing, each with the look its name gives it.
        for name in (LaunchArguments.value("-sampleOwn") ?? "").split(separator: ",") {
            try await backend.addCustom(named: String(name), side: .spend)
        }
        // Category sides (brief 70): `-sampleOwnIncome <name,name,…>` own categories for money in, `-sampleOtherSide
        // <id,id,…>` categories offered for the other direction too (ids, or one's own by name).
        for name in (LaunchArguments.value("-sampleOwnIncome") ?? "").split(separator: ",") {
            try await backend.addCustom(named: String(name), side: .income)
        }
        for key in (LaunchArguments.value("-sampleOtherSide") ?? "").split(separator: ",").map(String.init) {
            let list = try await backend.categories()
            try await backend.setOtherSide(true, for: list.id(named: key) ?? key)
        }
        // Reproduce a spending-only category from an existing store (brief 80).
        for id in (LaunchArguments.value("-sampleNoOtherSide") ?? "").split(separator: ",").map(String.init) {
            try await backend.setOtherSide(false, for: id)
        }
        if let key = LaunchArguments.value("-sampleRenameCategory"), let name = LaunchArguments.value("-categoryName") {
            let id = try await backend.categories().id(named: key) ?? key
            try await backend.rename(id, to: name)
        }
        // `-sampleTourOnly` (brief 397, the App Store screenshots): only the tour's nine months up to today, without the
        // February 2026 files below (the PayPal line and the engine's PayPal and CAMT samples), which leave the months
        // before the tour's at €0 and dip the graph.
        // Brief 426d: `-sampleAccounts <setup>` (`AccountsSample`) too, so its accounts span the tour's months alone.
        let tourOnly = LaunchArguments.current.contains("-sampleTourOnly") || AccountsSample.setup != nil
        // `-sampleMadeUpNames` (the App Store screenshots): the tour's contracts under made-up names (`MadeUpContracts`).
        let madeUpNames = LaunchArguments.current.contains("-sampleMadeUpNames")
        var tourFile = TourData.vrBankCSV(now: .now)
        if madeUpNames { tourFile = MadeUpContracts.rename(tourFile) }
        // `-sampleSavingsAccount <name>` (the App Store's Accounts screenshot): a made-up savings account beside the
        // tour's, €200 a month moved to it from the tour's (`SavingsAccount`).
        let savingsAccount = LaunchArguments.value("-sampleSavingsAccount")
        if savingsAccount != nil { tourFile = SavingsAccount.withTransfers(tourFile, now: .now) }
        var files = [ImportFile(name: "Umsaetze-Girokonto.csv", data: Data(tourFile.utf8))]
        if savingsAccount != nil {
            files.append(ImportFile(name: "Umsaetze-Sparkonto.csv", data: Data(SavingsAccount.file(now: .now).utf8)))
        }
        if !tourOnly {
            files.append(ImportFile(name: "Umsaetze-Girokonto-Februar.csv", data: Data(paypalBankLine.utf8)))
        }
        if LaunchArguments.current.contains("-sampleLongName") {
            files.append(ImportFile(name: "Umsaetze-Lange-Namen.csv", data: Data(longNameLines(now: .now).utf8)))
        }
        if LaunchArguments.current.contains("-sampleDay31") {
            files.append(ImportFile(name: "Umsaetze-Monatsende.csv", data: Data(day31Line(now: .now).utf8)))
        }
        if LaunchArguments.current.contains("-sampleRefund") {
            files.append(ImportFile(name: "Umsaetze-Retoure.csv", data: Data(refundLine(now: .now).utf8)))
        }
        if LaunchArguments.current.contains("-sampleShopLines") {
            files.append(ImportFile(name: "Umsaetze-Kleiderkreisel.csv", data: Data(shopLines(now: .now).utf8)))
        }
        if LaunchArguments.current.contains("-sampleQuickSort") {
            files.append(ImportFile(name: "Umsaetze-Privat.csv", data: Data(quickSortLines(now: .now).utf8)))
        }
        // Brief 387: a pet shop eleven times, whose category the sample hasn't ticked: the quick sort's first suggestion.
        if LaunchArguments.current.contains("-sampleSuggestion") {
            files.append(ImportFile(name: "Umsaetze-Tier.csv", data: Data(petShopLines(now: .now).utf8)))
        }
        // Brief 390: `-sampleLoss` a month that ends below zero, `-sampleLarge` one with six-digit amounts.
        if LaunchArguments.current.contains("-sampleLoss") {
            files.append(ImportFile(name: "Umsaetze-Umzug.csv", data: Data(line(monthsBack: 4, "Fiktiv Umzug & Moebel", -1_334).utf8)))
        }
        if LaunchArguments.current.contains("-sampleLarge") {
            files.append(ImportFile(name: "Umsaetze-Verkauf.csv", data: Data(line(monthsBack: 1, "Fiktiv Autohaus", 248_500).utf8)))
            files.append(ImportFile(name: "Umsaetze-Kauf.csv", data: Data(line(monthsBack: 1, "Fiktiv Baugesellschaft", -132_700).utf8)))
        }
        let sharedBill = LaunchArguments.current.contains("-sampleSharedBill")
        if sharedBill {
            files.append(ImportFile(name: "Umsaetze-Ferienhaus.csv", data: Data(SharedBill.lines(now: .now).utf8)))
        }
        let paybackGroup = LaunchArguments.current.contains("-samplePaybackGroup")
        if paybackGroup {
            files.append(ImportFile(name: "Umsaetze-Geteilt.csv", data: Data(paybackGroupLines(now: .now).utf8)))
        }
        let fixedCosts = LaunchArguments.current.contains("-sampleFixedCosts")
        if fixedCosts {
            for id in FixedCostSample.categories.values where !chosen.contains(id) { try await ledger.choose(id) }
            files.append(ImportFile(name: "Umsaetze-Vorjahr.csv", data: Data(fixedCostLines(now: .now).utf8)))
        }
        if LaunchArguments.current.contains("-sampleNotCounted") {
            let lines = notCountedLines(now: .now)
            files.append(ImportFile(name: "Umsaetze-Sparen.csv", data: Data(lines.current.utf8)))
            files.append(ImportFile(name: "Umsaetze-Tagesgeld.xml", data: Data(lines.savings.utf8)))
        }
        if let setup = AccountsSample.setup { files += AccountsSample.files(setup) }
        for name in ["sample-paypal.csv", "sample-camt.xml"] where !tourOnly {
            let parts = name.split(separator: ".")
            if let url = Bundle.main.url(forResource: String(parts[0]), withExtension: String(parts[1])) {
                files.append(ImportFile(name: name, data: try Data(contentsOf: url)))
            }
        }
        _ = try await backend.importFiles(files)
        // `-sampleAccountName <name>` (brief 397's screenshots): the accounts named without a bank's brand ("Bank", the
        // engine's own name for an account of a bank it doesn't know by name).
        if let name = LaunchArguments.value("-sampleAccountName") {
            try await ledger.renameAccountsForSample(to: name)
            try await backend.refresh()
        }
        if let savingsAccount { try await SavingsAccount.finish(backend, name: savingsAccount) }
        if madeUpNames { try await MadeUpContracts.sort(backend) }
        // The made-up payback, linked as in the tour; `-sampleNoPayback` leaves it to be linked by hand (brief 203).
        if !LaunchArguments.current.contains("-sampleNoPayback") { try await TourData.linkSamplePayback(in: backend) }
        if paybackGroup { try await sortPaybackGroup(backend) }
        if sharedBill { try await SharedBill.link(backend) }
        if fixedCosts { try await sortFixedCosts(backend) }
        if let setup = AccountsSample.setup { try await AccountsSample.finish(setup, backend) }
        // Confirmation screenshots: give a category made-up primary payments, never changing the real store.
        if let key = LaunchArguments.value("-sampleCategoryPayments"),
           let id = try await backend.categories().id(named: key) ?? (backend.summary.chosen.contains { $0.id == key } ? key : nil) {
            let count = LaunchArguments.value("-sampleCategoryPaymentCount").flatMap(Int.init) ?? 12
            let payments = try await ledger.allStoredPayments().filter { $0.categorySource != .structural }.prefix(max(0, count))
            for payment in payments { try await ledger.setCategory(payment.id, category: id, source: .manual) }
            try await backend.refresh()
        }
        // Own names (brief 44): on unless `-ownNames off` (the sample's settings outlive a launch); `-sampleNames` names
        // the bakery's shop and one dinner.
        backend.setOwnNames(LaunchArguments.value("-ownNames") != "off")
        // Brief 314: `-subtractPaybacks off` counts the sample's linked payments as booked.
        backend.setSubtractPaybacks(LaunchArguments.value("-subtractPaybacks") != "off")
        if LaunchArguments.current.contains("-sampleNames") { try await addNames(backend) }
        return (backend, storage)
    }

    /// Exact payment count over the preceding year, made-up bank lines only. Uses the real reader and ledger.
    static func sizedFile(size: Int, now: Date = .now) -> ImportFile {
        let calendar = ReceiptDay.calendar
        var lines = ["IBAN Auftragskonto;Buchungstag;Valutadatum;Name Zahlungsbeteiligter;Buchungstext;Verwendungszweck;Betrag;Währung;Soll/Haben;Saldo nach Buchung"]
        let shops = ["REWE Markt GmbH", "LIDL DIENSTLEISTUNG", "Fiktiva Cafe", "Fictional Employer", "Fiktiv Shop"]
        for index in 0..<size {
            let day = ReceiptDay.day(calendar.date(byAdding: .day, value: -(index % 365), to: now) ?? now)
            let parts = day.split(separator: "-")
            let date = "\(parts[2]).\(parts[1]).\(parts[0])"
            lines.append(";\(date);\(date);\(shops[index % shops.count]);Lastschrift;Fictional payment \(index);\(10 + index % 80),50;EUR;\(index % 5 == 3 ? "H" : "S");")
        }
        return ImportFile(name: "Umsaetze-Fiktiv.csv", data: Data((lines.joined(separator: "\n") + "\n").utf8))
    }

    /// `-sampleLongName` (brief 47, the long press's menu with a long bank name): three made-up purchases this month
    /// under one long marketplace-style bank name, as PayPal writes some.
    private static func longNameLines(now: Date) -> String {
        let calendar = ReceiptDay.calendar
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "dd.MM.yyyy"
        let start = calendar.date(from: calendar.dateComponents([.year, .month], from: now)) ?? now
        let days = [1, 3, 5].map { formatter.string(from: calendar.date(byAdding: .day, value: $0, to: start) ?? start) }
        let name = "FKV Fiktiv Secondhand-Marktplatz - Kleiderkreisel Europe"
        return """
            IBAN Auftragskonto;Buchungstag;Valutadatum;Name Zahlungsbeteiligter;Buchungstext;Verwendungszweck;Betrag;Währung;Soll/Haben;Saldo nach Buchung
            ;\(days[0]);\(days[0]);\(name);Lastschrift;Bestellung 1001;14,50;EUR;S;
            ;\(days[1]);\(days[1]);\(name);Lastschrift;Bestellung 1002;22,00;EUR;S;
            ;\(days[2]);\(days[2]);\(name);Lastschrift;Bestellung 1003;9,90;EUR;S;

            """
    }

    /// One made-up payment on the 12th, so many months back, in whole euros.
    private static func line(monthsBack: Int, _ name: String, _ euros: Int) -> String {
        let calendar = ReceiptDay.calendar
        let thisMonth = calendar.date(from: calendar.dateComponents([.year, .month], from: .now)) ?? .now
        let month = calendar.date(byAdding: .month, value: -monthsBack, to: thisMonth) ?? thisMonth
        let day = "12." + ReceiptDay.day(month).split(separator: "-").prefix(2).reversed().joined(separator: ".")
        return """
            IBAN Auftragskonto;Buchungstag;Valutadatum;Name Zahlungsbeteiligter;Buchungstext;Verwendungszweck;Betrag;Währung;Soll/Haben;Saldo nach Buchung
            ;\(day);\(day);\(name);\(euros < 0 ? "Lastschrift" : "Gutschrift");Rechnung 3901;\(abs(euros)),00;EUR;\(euros < 0 ? "S" : "H");

            """
    }

    /// `-sampleDay31` (brief 55, the day's tile at its widest, "31."): one made-up REWE purchase on the newest 31st up to
    /// today, so Groceries and REWE's month show it.
    private static func day31Line(now: Date) -> String {
        let calendar = ReceiptDay.calendar
        let thisMonth = calendar.date(from: calendar.dateComponents([.year, .month], from: now)) ?? now
        let last = (0..<12).lazy.compactMap { back -> Date? in
            guard let month = calendar.date(byAdding: .month, value: -back, to: thisMonth),
                  let day = calendar.date(byAdding: .day, value: 30, to: month),
                  calendar.component(.day, from: day) == 31, day <= now else { return nil }
            return day
        }.first ?? now
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "dd.MM.yyyy"
        let day = formatter.string(from: last)
        return """
            IBAN Auftragskonto;Buchungstag;Valutadatum;Name Zahlungsbeteiligter;Buchungstext;Verwendungszweck;Betrag;Währung;Soll/Haben;Saldo nach Buchung
            ;\(day);\(day);REWE Markt GmbH;Kartenzahlung;REWE SAGT DANKE;31,40;EUR;S;

            """
    }

    /// `-sampleRefund` (brief 55, a name's month with only a refund): a made-up Zalando refund on the 1st of this month,
    /// a month without a Zalando purchase (the sample orders from it every third month).
    private static func refundLine(now: Date) -> String {
        let calendar = ReceiptDay.calendar
        let first = calendar.date(from: calendar.dateComponents([.year, .month], from: now)) ?? now
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "dd.MM.yyyy"
        let day = formatter.string(from: first)
        return """
            IBAN Auftragskonto;Buchungstag;Valutadatum;Name Zahlungsbeteiligter;Buchungstext;Verwendungszweck;Betrag;Währung;Soll/Haben;Saldo nach Buchung
            ;\(day);\(day);Zalando SE;Gutschrift;Retoure;40,00;EUR;H;

            """
    }

    /// `-sampleShopLines` (brief 77, the search finding a name through the bank's other line): made-up second-hand
    /// purchases and one sale at a marketplace whose bank line changed during the year (brief 76's example): "MGP Vinted
    /// - Kleiderkreisel" four and three months ago, "Vinted, UAB" since. One shop, so it shows the newest line, and a
    /// search for "Kleider" finds it by the older one. Made-up dates and amounts.
    private static func shopLines(now: Date) -> String {
        let calendar = ReceiptDay.calendar
        let thisMonth = calendar.date(from: calendar.dateComponents([.year, .month], from: now)) ?? now
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "dd.MM.yyyy"
        func day(monthsBack: Int, _ day: Int) -> String {
            let month = calendar.date(byAdding: .month, value: -monthsBack, to: thisMonth) ?? thisMonth
            return formatter.string(from: calendar.date(byAdding: .day, value: day - 1, to: month) ?? month)
        }
        let old = "MGP Vinted - Kleiderkreisel", new = "Vinted, UAB"
        let rows = [(day(monthsBack: 4, 13), old, "Bestellung 2201", "18,50", "S"),
                    (day(monthsBack: 3, 9), old, "Bestellung 2202", "24,00", "S"),
                    (day(monthsBack: 2, 16), new, "Bestellung 2203", "12,90", "S"),
                    (day(monthsBack: 1, 12), new, "Verkauf Jacke", "35,00", "H"),
                    (day(monthsBack: 1, 22), new, "Bestellung 2204", "29,40", "S")]
        let lines = rows.map { ";\($0.0);\($0.0);\($0.1);\($0.4 == "H" ? "Gutschrift" : "Lastschrift");\($0.2);\($0.3);EUR;\($0.4);" }
        return (["IBAN Auftragskonto;Buchungstag;Valutadatum;Name Zahlungsbeteiligter;Buchungstext;Verwendungszweck;Betrag;Währung;Soll/Haben;Saldo nach Buchung"]
                + lines).joined(separator: "\n") + "\n"
    }

    /// `-sampleSuggestion` (brief 387): made-up purchases at a pet shop chain the shop list knows.
    private static func petShopLines(now: Date) -> String {
        let calendar = ReceiptDay.calendar
        let thisMonth = calendar.date(from: calendar.dateComponents([.year, .month], from: now)) ?? now
        let rows = [(1, 9, "31,97"), (2, 12, "24,48"), (3, 8, "42,15"), (4, 15, "18,99"), (5, 11, "36,40"), (6, 13, "27,80"),
                    (7, 10, "22,35"), (8, 14, "29,90"), (1, 23, "12,49"), (2, 25, "16,80"), (3, 22, "9,95")].map { back, day, amount in
            let month = calendar.date(byAdding: .month, value: -back, to: thisMonth) ?? thisMonth
            let date = ReceiptDay.day(calendar.date(byAdding: .day, value: day - 1, to: month) ?? month)
            let shown = date.split(separator: "-").reversed().joined(separator: ".")
            return ";\(shown);\(shown);FRESSNAPF FIKTIVSTADT;Kartenzahlung;Fressnapf Einkauf;\(amount);EUR;S;"
        }
        return (["IBAN Auftragskonto;Buchungstag;Valutadatum;Name Zahlungsbeteiligter;Buchungstext;Verwendungszweck;Betrag;Währung;Soll/Haben;Saldo nach Buchung"]
                + rows).joined(separator: "\n") + "\n"
    }

    /// `-sampleQuickSort` (brief 99, the quick sort's cards): made-up personal payments no rule can sort, as a new
    /// person's first import has them: a made-up relative's monthly transfers in and one payment back to her, a made-up
    /// friend paid for a garage every month, and a made-up drinks shop a few times. Made-up names, dates and amounts.
    private static func quickSortLines(now: Date) -> String {
        let calendar = ReceiptDay.calendar
        let thisMonth = calendar.date(from: calendar.dateComponents([.year, .month], from: now)) ?? now
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "dd.MM.yyyy"
        let today = calendar.component(.day, from: now)
        func day(monthsBack: Int, _ day: Int) -> String {
            let month = calendar.date(byAdding: .month, value: -monthsBack, to: thisMonth) ?? thisMonth
            let shown = monthsBack == 0 ? min(day, today) : day
            return formatter.string(from: calendar.date(byAdding: .day, value: shown - 1, to: month) ?? month)
        }
        let months = ["Januar", "Februar", "März", "April", "Mai", "Juni", "Juli", "August", "September", "Oktober",
                      "November", "Dezember"]
        func monthName(_ back: Int) -> String {
            let month = calendar.date(byAdding: .month, value: -back, to: thisMonth) ?? thisMonth
            return months[calendar.component(.month, from: month) - 1]
        }
        var rows: [(String, String, String, String, String, String)] = []
        for back in 0..<7 {
            rows.append((day(monthsBack: back, 2), "Lena Beispiel", "Gutschrift", "Für dich \(monthName(back))", "150,00", "H"))
            rows.append((day(monthsBack: back, 4), "Jonas Fiktiv", "Überweisung", "Garage \(monthName(back))", "45,00", "S"))
        }
        rows.append((day(monthsBack: 1, 19), "Lena Beispiel", "Überweisung", "Kinokarten", "24,00", "S"))
        for (back, amount) in [(1, "18,40"), (2, "22,90"), (4, "15,60")] {
            rows.append((day(monthsBack: back, 11), "Fiktiv Getraenkequelle", "Kartenzahlung", "Getränke", amount, "S"))
        }
        let lines = rows.map { ";\($0.0);\($0.0);\($0.1);\($0.2);\($0.3);\($0.4);EUR;\($0.5);" }
        return (["IBAN Auftragskonto;Buchungstag;Valutadatum;Name Zahlungsbeteiligter;Buchungstext;Verwendungszweck;Betrag;Währung;Soll/Haben;Saldo nach Buchung"]
                + lines).joined(separator: "\n") + "\n"
    }

    /// `-sampleNotCounted` (brief 387, "Not counted"): over the last seven months a made-up fund's monthly purchase (€200
    /// and, since last month, €50 more) and a transfer of €400 to a made-up savings account of one's own, whose statement
    /// is imported too, so both sides of each transfer show; three months ago more is taken out of the fund than paid in.
    private static func notCountedLines(now: Date) -> (current: String, savings: String) {
        let calendar = ReceiptDay.calendar
        let thisMonth = calendar.date(from: calendar.dateComponents([.year, .month], from: now)) ?? now
        let iban = "DE61120300000000202052"                 // a made-up test account
        func day(_ back: Int, _ day: Int) -> String {
            let month = calendar.date(byAdding: .month, value: -back, to: thisMonth) ?? thisMonth
            return ReceiptDay.day(calendar.date(byAdding: .day, value: day - 1, to: month) ?? month)
        }
        var current = ["IBAN Auftragskonto;Buchungstag;Valutadatum;Name Zahlungsbeteiligter;Buchungstext;Verwendungszweck;Betrag;Währung;Soll/Haben;Saldo nach Buchung"]
        func add(_ day: String, _ who: String, _ text: String, _ amount: String, _ sign: String) {
            let date = day.split(separator: "-").reversed().joined(separator: ".")
            current.append(";\(date);\(date);\(who);Überweisung;\(text);\(amount);EUR;\(sign);")
        }
        var entries = ""
        for back in 1...7 {
            add(day(back, 16), "Trade Republic Bank GmbH", "Sparplan Weltfonds", "200,00", "S")
            if back == 1 { add(day(back, 16), "Trade Republic Bank GmbH", "Sparplan Europafonds", "50,00", "S") }
            if back == 3 { add(day(back, 22), "Trade Republic Bank GmbH", "Auszahlung Weltfonds", "650,00", "H") }
            add(day(back, 2), "Tagesgeldkonto", "Umbuchung Rücklage", "400,00", "S")
            entries += """
                <Ntry><Amt Ccy="EUR">400.00</Amt><CdtDbtInd>CRDT</CdtDbtInd><AcctSvcrRef>FICTIONAL-387-\(back)</AcctSvcrRef>
                <BookgDt><Dt>\(day(back, 2))</Dt></BookgDt><NtryDtls><TxDtls><RltdPties><Dbtr><Nm>Girokonto</Nm></Dbtr></RltdPties>
                <RmtInf><Ustrd>Umbuchung Rücklage</Ustrd></RmtInf></TxDtls></NtryDtls></Ntry>

                """
        }
        return (current.joined(separator: "\n") + "\n", """
            <?xml version="1.0" encoding="UTF-8"?>
            <Document xmlns="urn:iso:std:iso:20022:tech:xsd:camt.053.001.02"><BkToCstmrStmt><Stmt>
            <Id>FICTIONAL-387</Id><Acct><Id><IBAN>\(iban)</IBAN></Id><Ccy>EUR</Ccy><Svcr><FinInstnId><Nm>Fiktivbank</Nm></FinInstnId></Svcr></Acct>
            \(entries)</Stmt></BkToCstmrStmt></Document>
            """)
    }

    /// `-samplePaybackGroup` (brief 206, money paid back for several payments at once): made-up shared costs last month.
    /// Two dinners out (Eating out, with the month's Restaurant Fiktiva: three expenses to select) and two made-up
    /// friends paying their part back; a made-up language course and a made-up parent's two transfers towards it
    /// (Parents & family, with her monthly pocket money: two payments in to select). Made-up names, dates and amounts.
    private static func paybackGroupLines(now: Date) -> String {
        lastMonthFile(now: now, [
            (3, PaybackGroupNames.pizzeria, "Kartenzahlung", "Pizza mit Freunden", "48,00", "S"),
            (10, PaybackGroupNames.grill, "Kartenzahlung", "Grillabend", "36,00", "S"),
            (11, "Fiona Fiktiv", "Gutschrift", "Grillabend Anteil", "40,00", "H"),
            (18, "Felix Fiktiv", "Gutschrift", "Essen zurück", "100,00", "H"),
            (6, PaybackGroupNames.parent, "Gutschrift", PaybackGroupNames.allowance, "150,00", "H"),
            (8, "Fiktiv Sprachschule", "Lastschrift", "Sprachkurs Herbst", "200,00", "S"),
            (13, PaybackGroupNames.parent, "Gutschrift", PaybackGroupNames.allowance, "100,00", "H"),
        ])
    }

    /// A VR Bank file of made-up rows on days of last month: (day, name, Buchungstext, Verwendungszweck, euros as the
    /// bank writes them, "S" out or "H" in), without balances.
    private static func lastMonthFile(now: Date, _ rows: [(Int, String, String, String, String, String)]) -> String {
        let calendar = ReceiptDay.calendar
        let thisMonth = calendar.date(from: calendar.dateComponents([.year, .month], from: now)) ?? now
        let lastMonth = calendar.date(byAdding: .month, value: -1, to: thisMonth) ?? thisMonth
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "dd.MM.yyyy"
        func day(_ number: Int) -> String {
            formatter.string(from: calendar.date(byAdding: .day, value: number - 1, to: lastMonth) ?? lastMonth)
        }
        let lines = rows.map { ";\(day($0.0));\(day($0.0));\($0.1);\($0.2);\($0.3);\($0.4);EUR;\($0.5);" }
        return (["IBAN Auftragskonto;Buchungstag;Valutadatum;Name Zahlungsbeteiligter;Buchungstext;Verwendungszweck;Betrag;Währung;Soll/Haben;Saldo nach Buchung"]
                + lines).joined(separator: "\n") + "\n"
    }

    /// `-sampleSharedBill` (the App Store screenshots, 2026-12-10): a made-up holiday house last month for four people,
    /// paid in full, and three made-up friends paying their quarter back over the next days, each linked by hand, so the
    /// house's page lists three paybacks and "Your share, €120.00, counts as spent.". Sorted into Travel by hand.
    private enum SharedBill {
        static let house = "Ferienhaus Fiktivberg"
        static let friends = ["Lena Fiktiv", "Jonas Fiktiv", "Mia Fiktiv"]
        static let share = 120.0

        static func lines(now: Date) -> String {
            var rows: [(Int, String, String, String, String, String)] = [
                (20, house, "Kartenzahlung", "Hüttenwochenende", "480,00", "S"),
            ]
            for (index, friend) in friends.enumerated() {
                rows.append((21 + index, friend, "Gutschrift", "Anteil Ferienhaus", "120,00", "H"))
            }
            return PhoneSample.lastMonthFile(now: now, rows)
        }

        static func link(_ backend: PhoneBackend) async throws {
            let payments = try await backend.ledger.allStoredPayments()
            guard let expense = payments.first(where: { $0.place == house }) else { return }
            try await backend.ledger.setCategory(expense.id, category: "travel", source: .manual)
            for friend in friends {
                guard let incoming = payments.first(where: { $0.place == friend }) else { continue }
                _ = try await backend.setPayback(from: incoming.id, to: expense.id, amount: share)
            }
            try await backend.refresh()
        }
    }

    private enum PaybackGroupNames {
        static let pizzeria = "Pizzeria Fiktivo"
        static let grill = "Fiktiv Grillhaus"
        static let allowance = "Zuschuss Sprachkurs"
        /// The tour's made-up parent (her pocket money every month).
        static let parent = "Erika Mustermann"
    }

    /// The dinners into Eating out and the parent's transfers into Parents & family, by hand, so the lists to select
    /// from hold them whatever the sorting makes of the made-up names.
    private static func sortPaybackGroup(_ backend: PhoneBackend) async throws {
        for payment in try await backend.ledger.allStoredPayments() {
            let category: String
            if payment.counterparty == PaybackGroupNames.pizzeria || payment.counterparty == PaybackGroupNames.grill {
                category = "eating-out"
            } else if payment.counterparty == PaybackGroupNames.parent, payment.text.contains(PaybackGroupNames.allowance) {
                category = "parents-family"
            } else {
                continue
            }
            try await backend.ledger.setCategory(payment.id, category: category, source: .manual)
        }
        try await backend.refresh()
    }

    /// `-sampleFixedCosts` (brief 209, the fixed costs page): an older made-up statement and contracts over the last 14
    /// months, so a yearly payment is seen twice. The months before the tour's nine carry its regular payments (salary,
    /// pocket money, the rent at €750 before its raise to €780, the bills, cash) and groceries, so the average month stays
    /// a normal one; over all 14 months two subscriptions at one shop (StreamFiktiv €7.99 and €12.99), a yearly liability
    /// insurance (€498.96, so €41.58 a month), a quarterly account fee (€15) and a gym cancelled four months ago (€29.90,
    /// Ended). Made-up names, dates and amounts; this month's payments only up to today.
    private static func fixedCostLines(now: Date) -> String {
        let calendar = ReceiptDay.calendar
        let thisMonth = calendar.date(from: calendar.dateComponents([.year, .month], from: now)) ?? now
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "dd.MM.yyyy"
        let monthNames = ["Januar", "Februar", "März", "April", "Mai", "Juni", "Juli", "August", "September", "Oktober",
                          "November", "Dezember"]
        var lines = ["IBAN Auftragskonto;Buchungstag;Valutadatum;Name Zahlungsbeteiligter;Buchungstext;Verwendungszweck;Betrag;Währung;Soll/Haben;Saldo nach Buchung"]
        var seed = 11
        func next(_ range: Int) -> Int { seed = (seed * 1103 + 12345) % 65536; return seed % range }
        func euros(_ cents: Int) -> String { String(format: "%ld,%02ld", cents / 100, cents % 100) }
        func add(_ back: Int, _ day: Int, _ who: String, _ kind: String, _ text: String, _ euros: String, _ sign: String) {
            let month = calendar.date(byAdding: .month, value: -back, to: thisMonth) ?? thisMonth
            guard let date = calendar.date(byAdding: .day, value: day - 1, to: month), date <= now else { return }
            let shown = formatter.string(from: date)
            lines.append(";\(shown);\(shown);\(who);\(kind);\(text);\(euros);EUR;\(sign);")
        }
        for back in 0...13 {
            let month = calendar.date(byAdding: .month, value: -back, to: thisMonth) ?? thisMonth
            let name = monthNames[calendar.component(.month, from: month) - 1]
            // The months before the tour's statement (it starts eight months back): its regular payments go on.
            if back >= 9 {
                add(back, 1, "Fiktiv Werke GmbH", "Gehalt/Rente", "Gehalt \(name)", "2.450,00", "H")
                add(back, 2, "Fiktiv Hausverwaltung", "Dauerauftrag", "Miete \(name)", "750,00", "S")
                add(back, 3, "Erika Mustermann", "Gutschrift", "Taschengeld \(name)", "150,00", "H")
                add(back, 5, "Stadtwerke Fiktivstadt", "Lastschrift", "Abschlag Strom \(name)", "45,00", "S")
                add(back, 6, "Vodafone GmbH", "Lastschrift", "Mobilfunk \(name)", "29,99", "S")
                add(back, 7, "MVG", "Lastschrift", "Deutschlandticket \(name)", "58,00", "S")
                add(back, 8, "Spotify", "Lastschrift", "Spotify Premium", "10,99", "S")
                add(back, 9, "Netflix", "Lastschrift", "Netflix Abo", "13,99", "S")
                add(back, 18, "Geldautomat Fiktivbank", "Auszahlung", "Bargeldauszahlung", "100,00", "S")
                // Groceries at changing amounts (a fixed seed, as the tour's), so they never look like a contract.
                for week in 0..<4 {
                    add(back, 4 + week * 7, "REWE Markt GmbH", "Kartenzahlung", "REWE SAGT DANKE", euros(2_000 + next(4_500)), "S")
                    add(back, 6 + week * 7, "LIDL DIENSTLEISTUNG", "Kartenzahlung", "Lidl sagt Danke", euros(900 + next(2_500)), "S")
                }
            }
            add(back, 11, "StreamFiktiv", "Lastschrift", "StreamFiktiv Abo", "7,99", "S")
            add(back, 14, "StreamFiktiv", "Lastschrift", "StreamFiktiv Abo", "12,99", "S")
            if back >= 4 { add(back, 10, "Fiktiv Fitness GmbH", "Lastschrift", "Mitgliedsbeitrag \(name)", "29,90", "S") }
            if back == 13 || back == 1 {
                add(back, 15, "Fiktiv Versicherung AG", "Lastschrift", "Haftpflichtversicherung Jahresbeitrag", "498,96", "S")
            }
            if back % 3 == 1 { add(back, 28, "Fiktiv Bank", "Entgelt", "Kontoführung Quartal", "15,00", "S") }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// The contracts' categories (by hand, so the page shows the same tiles whatever the sorting makes of the names).
    private enum FixedCostSample {
        static let categories = ["StreamFiktiv": "subscriptions", "Fiktiv Versicherung AG": "insurance",
                                 "Fiktiv Bank": "fees", "Fiktiv Fitness GmbH": "sports-fitness"]
    }

    /// `-sampleMadeUpNames` (the App Store screenshots, 2026-12-10): the tour's file names real companies for four of its
    /// contracts, which the fixed costs page lists; the screenshots show made-up names in their place, in the style of
    /// the sample's others. A payment text that repeats the name changes with it. The tour itself keeps its file.
    private enum MadeUpContracts {
        /// The tour's name → the made-up one and the category the tour's name is sorted into, set by hand (the
        /// sorting knows nothing of the made-up names), so the totals and tiles stay the tour's.
        static let names: [String: (name: String, category: String)] = [
            "Vodafone GmbH": ("Fiktiva Mobilfunk GmbH", "internet-phone"),
            "MVG": ("Verkehrsbetriebe Fiktivstadt", "bus-train"),
            "Spotify": ("Musik Fiktiv", "subscriptions"),
            "Netflix": ("StreamFiktiv", "subscriptions"),
        ]

        /// The VR Bank file with each listed name replaced in the name column and inside the payment text.
        static func rename(_ csv: String) -> String {
            csv.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
                var fields = line.split(separator: ";", omittingEmptySubsequences: false).map(String.init)
                // ;Buchungstag;Valutadatum;Name Zahlungsbeteiligter;Buchungstext;Verwendungszweck;…
                guard fields.count > 5, let madeUp = names[fields[3]] else { return String(line) }
                fields[5] = fields[5].replacingOccurrences(of: fields[3], with: madeUp.name)
                fields[3] = madeUp.name
                return fields.joined(separator: ";")
            }.joined(separator: "\n")
        }

        static func sort(_ backend: PhoneBackend) async throws {
            let categories = Dictionary(uniqueKeysWithValues: names.values.map { ($0.name, $0.category) })
            for payment in try await backend.ledger.allStoredPayments() {
                guard let name = payment.counterparty, let category = categories[name] else { continue }
                try await backend.ledger.setCategory(payment.id, category: category, source: .manual)
            }
            try await backend.refresh()
        }
    }

    /// `-sampleSavingsAccount <name>` (the App Store's Accounts screenshot, 2026-12-11): a made-up savings account of one's
    /// own beside the tour's, named `<name>` ("Savings", "Sparkonto"; after `-sampleAccountName`, which names every
    /// account), in the VR Bank layout with a made-up IBAN and its balance after each booking. €200 moves to it from the
    /// tour's account on the 1st of each of the tour's nine months: the tour's file gets the transfers out too, its
    /// balances counted on with them, so both accounts stay known. Both sides are sorted as Own transfers by hand, so
    /// the months' results stay the tour's. The tour itself never gets them.
    private enum SavingsAccount {
        static let iban = "DE45120300000000202053"           // a made-up test account
        static let opening = 0                               // cents before the first transfer: it holds only the
                                                             // transfers, so today's total is the other shots'
        static let monthly = 20_000
        static let text = "Umbuchung Sparkonto"
        static let fromName = "Girokonto"                    // the savings side's other party: the tour's account
        static let header = "IBAN Auftragskonto;Buchungstag;Valutadatum;Name Zahlungsbeteiligter;Buchungstext;"
            + "Verwendungszweck;Betrag;Währung;Soll/Haben;Saldo nach Buchung"

        /// The 1st of each of the tour's nine months, oldest first, as the bank writes a day ("01.11.2026").
        static func days(now: Date) -> [String] {
            let calendar = ReceiptDay.calendar
            let thisMonth = calendar.date(from: calendar.dateComponents([.year, .month], from: now)) ?? now
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "de_DE")
            formatter.calendar = calendar
            formatter.timeZone = calendar.timeZone
            formatter.dateFormat = "dd.MM.yyyy"
            return (0..<9).reversed().compactMap { back in
                calendar.date(byAdding: .month, value: -back, to: thisMonth).map(formatter.string(from:))
            }
        }

        /// The tour's file with a transfer out to the savings account after each 1st's other bookings, and every
        /// balance after it counted on.
        static func withTransfers(_ csv: String, now: Date) -> String {
            let lines = csv.split(separator: "\n").map(String.init)
            // ;Buchungstag;Valutadatum;Name Zahlungsbeteiligter;Buchungstext;Verwendungszweck;Betrag;Währung;Soll/Haben;Saldo nach Buchung
            var rows = lines.dropFirst().map { $0.split(separator: ";", omittingEmptySubsequences: false).map(String.init) }
            guard let first = rows.first, rows.allSatisfy({ $0.count == 10 }),
                  let firstAmount = cents(first[6]), let firstBalance = cents(first[9]) else {
                preconditionFailure("-sampleSavingsAccount: the tour's file is no longer in the VR Bank layout it expects")
            }
            var balance = firstBalance - (first[8] == "S" ? -firstAmount : firstAmount)
            for day in days(now: now) {
                let index = rows.lastIndex { sortable($0[1]) <= sortable(day) }.map { $0 + 1 } ?? 0
                rows.insert(["", day, day, "Sparkonto", "Dauerauftrag", text, euros(monthly), "EUR", "S", ""], at: index)
            }
            for index in rows.indices {
                guard let amount = cents(rows[index][6]) else { continue }
                balance += rows[index][8] == "S" ? -amount : amount
                rows[index][9] = euros(balance)
            }
            return ([lines[0]] + rows.map { $0.joined(separator: ";") }).joined(separator: "\n") + "\n"
        }

        /// The savings account's own file: each month's €200 in, its balance after it.
        static func file(now: Date) -> String {
            var balance = opening
            let rows = days(now: now).map { day -> String in
                balance += monthly
                return "\(iban);\(day);\(day);\(fromName);Gutschrift;\(text);\(euros(monthly));EUR;H;\(euros(balance))"
            }
            return ([header] + rows).joined(separator: "\n") + "\n"
        }

        /// Both sides as Own transfers, and the savings account's name.
        static func finish(_ backend: PhoneBackend, name: String) async throws {
            var savings: String?
            for payment in try await backend.ledger.allStoredPayments() where payment.text.contains(text) {
                try await backend.ledger.setCategory(payment.id, category: CategoryCatalog.ownTransfers, source: .manual)
                if payment.counterparty == fromName { savings = payment.account }
            }
            if let savings { try await backend.ledger.renameAccountsForSample(to: name, only: savings) }
            try await backend.refresh()
        }

        /// "1.234,56" → 123456.
        private static func cents(_ text: String) -> Int? {
            Int(text.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ""))
        }

        /// 123456 → "1.234,56", as the bank writes it (a minus before a balance below zero).
        private static func euros(_ cents: Int) -> String {
            var whole = String(abs(cents) / 100), groups = ""
            while whole.count > 3 {
                groups = "." + whole.suffix(3) + groups
                whole.removeLast(3)
            }
            return (cents < 0 ? "-" : "") + whole + groups + "," + String(format: "%02d", abs(cents) % 100)
        }

        /// "01.11.2026" → "2026-11-01", which sorts by day.
        private static func sortable(_ day: String) -> String {
            day.split(separator: ".").reversed().joined(separator: "-")
        }
    }

    private static func sortFixedCosts(_ backend: PhoneBackend) async throws {
        for payment in try await backend.ledger.allStoredPayments() {
            guard let name = payment.counterparty, let category = FixedCostSample.categories[name] else { continue }
            try await backend.ledger.setCategory(payment.id, category: category, source: .manual)
        }
        try await backend.refresh()
    }

    /// The bank's side of the sample PayPal export's purchase at Märchenladen (made up, in the VR Bank layout): with the
    /// PayPal export imported too it is an own transfer, so the sample has one to open
    /// (`-sampleCategory "Own transfers" -sampleMonth 2026-02 -samplePhoneTransaction PayPal`).
    private static let paypalBankLine = """
        IBAN Auftragskonto;Buchungstag;Valutadatum;Name Zahlungsbeteiligter;Buchungstext;Verwendungszweck;Betrag;Währung;Soll/Haben;Saldo nach Buchung
        ;03.02.2026;03.02.2026;PayPal Europe S.a.r.l. et Cie S.C.A;Lastschrift;Ihr Einkauf bei Märchenladen;18,90;EUR;S;

        """

    /// `-sampleReceipts`: made-up receipts kept through the real flow (`saveReceipt`): a card receipt waiting for its bank
    /// payment (Groceries), a cash one after this month's withdrawal (Eating out; Cash shows its covered row), one joined
    /// to the month's first REWE payment, and a card receipt in pounds (only in Settings → Receipts until joined).
    static func addReceipts(_ phone: PhoneBackend, now: Date = .now) async throws {
        let calendar = ReceiptDay.calendar
        let today = ReceiptDay.day(now)
        func day(_ offset: Int, from start: String = today) -> String {
            let date = calendar.date(byAdding: .day, value: offset, to: ReceiptDay.date(start) ?? now) ?? now
            return min(ReceiptDay.day(date), today)
        }
        let payments = try await phone.ledger.allStoredPayments()
        let month = String(today.prefix(7))
        func draft(_ shop: String, _ date: String, _ total: Double, _ method: ReceiptMethod, _ category: String?,
                   currency: String = "EUR", rows: [String]) -> ReceiptDraft {
            ReceiptDraft(date: date, shop: shop, total: total, currency: currency, method: method, category: category,
                         categorySource: category == nil ? .none : .starter, rows: rows, from: "text")
        }
        _ = try await phone.saveReceipt(draft(ReceiptSample.shop, day(-1), 27.65, .card, "groceries",
                                              rows: ReceiptSample.textRows))
        if let withdrawal = payments.last(where: { $0.counterparty?.contains("Geldautomat") == true }) {
            _ = try await phone.saveReceipt(draft("Cafe Fiktiva", day(2, from: withdrawal.bookingDate), 8.40, .cash,
                                                  "eating-out", rows: ["CAFE FIKTIVA", "Cappuccino 3,40", "Croissant 2,20",
                                                                       "Apfelschorle 2,80", "8,40"]))
        }
        if let rewe = payments.first(where: { $0.bookingDate.hasPrefix(month) && $0.counterparty == "REWE Markt GmbH" }) {
            let total = -rewe.amountValue
            let amount = ReceiptAmount.field(total, language: .german)
            _ = try await phone.saveReceipt(draft("REWE", rewe.bookingDate, total, .card, "groceries",
                                                  rows: ["REWE Markt GmbH", "Fiktivstraße 1", "SUMME EUR \(amount)",
                                                         "Geg. Mastercard EUR \(amount)"]))
        }
        _ = try await phone.saveReceipt(draft("Fictional Bookshop", day(-3), 12.40, .card, nil, currency: "GBP",
                                              rows: ["FICTIONAL BOOKSHOP", "1 Example Lane, London", "TOTAL £12.40",
                                                     "CARD PAYMENT"]))
    }

    /// `-sampleCash`: made-up cash entered by hand (brief 33), around the sample's withdrawal on the 18th of each month:
    /// this month a gift from grandma (€50, Parents & family), a flea market paid from it (€12, Clothes), an ice cream
    /// after the withdrawal (€6.50, Eating out, automatic); last month a bike sold (€80, not sorted) and a cinema ticket
    /// paid from it (€11, automatic).
    /// `-sampleShopReceipt` (brief 47, the receipt page's "All from" card): a cash receipt this month from the shop of
    /// the sample's weekly LIDL payments, so its name has more payments. Made up.
    static func addShopReceipt(_ phone: PhoneBackend, now: Date = .now) async throws {
        let calendar = ReceiptDay.calendar
        let start = calendar.date(from: calendar.dateComponents([.year, .month], from: now)) ?? now
        let date = min(ReceiptDay.day(calendar.date(byAdding: .day, value: 1, to: start) ?? start), ReceiptDay.day(now))
        _ = try await phone.saveReceipt(ReceiptDraft(date: date, shop: "LIDL DIENSTLEISTUNG", total: 7.85, currency: "EUR",
                                                     method: .cash, category: "groceries", categorySource: .starter,
                                                     rows: ["LIDL", "Brot 2,49", "Milch 1,19", "Äpfel 4,17", "SUMME 7,85"],
                                                     from: "text"))
    }

    static func addCash(_ phone: PhoneBackend, now: Date = .now) async throws {
        let calendar = ReceiptDay.calendar
        let today = ReceiptDay.day(now)
        let thisMonth = calendar.date(from: calendar.dateComponents([.year, .month], from: now)) ?? now
        func day(_ number: Int, monthsBack: Int = 0) -> String {
            let month = calendar.date(byAdding: .month, value: -monthsBack, to: thisMonth) ?? thisMonth
            let date = calendar.date(byAdding: .day, value: number - 1, to: month) ?? month
            return min(ReceiptDay.day(date), today)
        }
        let gift = try await phone.addCashEntry(CashEntryDraft(direction: .in, amount: 50, date: day(3),
                                                               what: "Geburtstag Oma", category: "parents-family"))
        try await phone.addCashEntry(CashEntryDraft(direction: .out, amount: 12, date: day(6), what: "Flohmarkt",
                                                    category: "clothes", paidFrom: gift.id))
        try await phone.addCashEntry(CashEntryDraft(direction: .out, amount: 6.50, date: day(20), what: "Eis mit Freunden",
                                                    category: "eating-out"))
        try await phone.addCashEntry(CashEntryDraft(direction: .in, amount: 80, date: day(10, monthsBack: 1),
                                                    what: "Fahrrad verkauft"))
        try await phone.addCashEntry(CashEntryDraft(direction: .out, amount: 11, date: day(12, monthsBack: 1),
                                                    what: "Kino", category: "other"))
    }

    /// `-sampleReceiptQuestion`: bank payments the made-up receipt (27,65 on 26 Oct 2026) may be: two of its exact amount
    /// and one €20 more at the same shop, so saving it asks "Is this the same payment?".
    static func addQuestionPayments(_ phone: PhoneBackend) async throws {
        let csv = """
            IBAN Auftragskonto;Buchungstag;Valutadatum;Name Zahlungsbeteiligter;Buchungstext;Verwendungszweck;Betrag;Währung;Soll/Haben;Saldo nach Buchung
            ;26.10.2026;26.10.2026;MUSTERMARKT LINDE;Kartenzahlung;Girocard 4711;27,65;EUR;S;
            ;27.10.2026;27.10.2026;MUSTERMARKT LINDE;Kartenzahlung;Girocard 4712;27,65;EUR;S;
            ;27.10.2026;27.10.2026;MUSTERMARKT LINDE;Kartenzahlung;Girocard 4713;47,65;EUR;S;

            """
        _ = try await phone.importFiles([ImportFile(name: "Umsaetze-Fragen.csv", data: Data(csv.utf8))])
    }

    /// `-sampleImportQuestion`: two made-up card receipts wait for their bank payments, then a made-up bank file brings
    /// two payments of each one's amount, so after that import both are asked ("Is this the same payment?"), one after
    /// the other: Later on the first shows the second.
    /// Two fictional files with distinct purchases on the same day and for the same amount.
    static func importCheckOriginal(includeCounterparty: Bool = true) -> ImportFile {
        importCheckFile(name: "Umsaetze-Cafe.csv", shop: "Wolkencafé", includeCounterparty: includeCounterparty)
    }
    static var importCheckFile: ImportFile { importCheckFile(name: "Umsaetze-Buecher.csv", shop: "Mondbuchhandlung") }

    private static func importCheckFile(name: String, shop: String, includeCounterparty: Bool = true) -> ImportFile {
        let csv = """
        IBAN Auftragskonto;Buchungstag;Valutadatum;Name Zahlungsbeteiligter;Buchungstext;Verwendungszweck;Betrag;Währung;Soll/Haben;Saldo nach Buchung
        ;07.02.2026;07.02.2026;\(includeCounterparty ? shop : "");Kartenzahlung;Kartenzahlung bei \(shop);20,00;EUR;S;
        """
        return ImportFile(name: name, data: Data(csv.utf8))
    }

    static func addImportQuestions(_ phone: PhoneBackend, now: Date = .now) async throws {
        let calendar = ReceiptDay.calendar
        func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: now) ?? now }
        func bank(_ date: Date) -> String {
            let parts = ReceiptDay.day(date).split(separator: "-")
            return "\(parts[2]).\(parts[1]).\(parts[0])"
        }
        let receipts: [(shop: String, day: Int, total: Double, category: String)] = [
            ("Mustermarkt Linde", -3, 31.17, "groceries"), ("Pizzeria Fiktiva", -2, 23.43, "eating-out"),
        ]
        var rows = ["IBAN Auftragskonto;Buchungstag;Valutadatum;Name Zahlungsbeteiligter;Buchungstext;Verwendungszweck;Betrag;Währung;Soll/Haben;Saldo nach Buchung"]
        for (index, receipt) in receipts.enumerated() {
            let amount = ReceiptAmount.field(receipt.total, language: .german)
            _ = try await phone.saveReceipt(ReceiptDraft(
                date: ReceiptDay.day(day(receipt.day)), shop: receipt.shop, total: receipt.total, currency: "EUR",
                method: .card, category: receipt.category, categorySource: .starter,
                rows: [receipt.shop.uppercased(), "SUMME EUR \(amount)", "Geg. girocard EUR \(amount)"], from: "text"))
            for (offset, card) in [(receipt.day, 4720 + 2 * index), (receipt.day + 1, 4721 + 2 * index)] {
                let date = bank(day(min(offset, 0)))
                rows.append(";\(date);\(date);\(receipt.shop.uppercased());Kartenzahlung;Girocard \(card);\(amount);EUR;S;")
            }
        }
        let csv = rows.joined(separator: "\n") + "\n"
        _ = try await phone.importFiles([ImportFile(name: "Umsaetze-Belege.csv", data: Data(csv.utf8))])
    }

    /// A made-up unknown bank's CSV (the engine's fixture), for the layout confirmation sheet (`-sampleLayout`).
    static func unknownBankFile() -> ImportFile? {
        guard let url = Bundle.main.url(forResource: "sample-unknown-bank", withExtension: "csv"),
              let data = try? Data(contentsOf: url) else { return nil }
        return ImportFile(name: "Fiktivbank-Umsaetze.csv", data: data)
    }
}
#endif
