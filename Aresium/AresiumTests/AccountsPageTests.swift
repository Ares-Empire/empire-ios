import Foundation
import Testing
@testable import Aresium

/// Brief 426d: the Accounts page as `AccountsPage` reads it from the engine's projection. Made-up projections only.
struct AccountsPageTests {
    // MARK: - unknown is never €0

    @Test func anUnknownTotalOrBalanceNeverShowsAsZero() throws {
        let page = try #require(Self.page(Self.partial()))
        #expect(page.chartMode == .change)
        #expect(page.header == AccountsPage.Header(amount: "+€4,925", caption: "since April"))

        let accounts = try #require(page.accountsAt("2026-11"))
        #expect(accounts.heading == "Accounts on 30 November, 1 of 3 known")
        let unknown = try #require(accounts.rows.first { $0.id == "tr" })
        #expect(unknown.balance == nil)
        #expect(unknown.source == .unknown && unknown.sourceLine == "Balance unknown")
        #expect(!accounts.rows.compactMap(\.balance).contains { $0 == "€0" || $0 == "€0.00" })

        let row = page.numbersRow("2026-11")
        #expect(row.total == "—" && row.caption == "1 of 3 known")
        #expect(row.change == "+€647 in November")
        #expect(row.spoken == "Accounts, Balance unknown, 1 of 3 known, plus €647 in November")
    }

    @Test func noHeaderAmountWhenNeitherTotalNorTodaysChangeIsKnown() throws {
        // Today's month is missing from the months: no change since the start to show either.
        let page = try #require(Self.page(Self.projection(latest: Self.point("2026-12-02", total: nil),
                                                          months: ["2026-11": Self.month("2026-11-30")])))
        #expect(page.header == AccountsPage.Header(amount: nil, caption: nil))
    }

    @Test func aKnownTotalShowsWithItsDay() throws {
        let page = try #require(Self.page(Self.allKnown()))
        #expect(page.chartMode == .total)
        #expect(page.header == AccountsPage.Header(amount: "€9,105", caption: "on 2 December"))
        #expect(page.numbersRow("2026-11").total == "€9,105" && page.numbersRow("2026-11").caption == "on 2 Dec")
        #expect(page.accountsAt("2026-10")?.heading == "Accounts on 31 October")
    }

    @Test func aNegativeBalanceHasItsMinusBeforeTheCurrency() {
        #expect(AccountsPage.balance(-12_000, language: .english) == "−€120")
        #expect(AccountsPage.balance(-12_000, language: .german) == "−120\u{a0}€")
        #expect(AccountsPage.balance(0, language: .english) == "€0")
        #expect(AccountsPage.preciseBalance(-12_050, language: .english) == "−€120.50")
        #expect(AccountsPage.preciseBalance(-12_050, language: .german) == "−120,50\u{a0}€")
        #expect(AccountsPage.preciseSigned(0, language: .english) == "€0.00")
        #expect(AccountsPage.preciseSigned(5, language: .english) == "+€0.05")
    }

    // MARK: - the month's card

    @Test func ownTransfersAndCountedDifferentlyOnlyWhenNotZero() throws {
        let page = try #require(Self.page(Self.allKnown()))
        let november = try #require(page.card("2026-11"))
        #expect(november.lines.map(\.title) == ["Result", "Savings & investing"])
        #expect(november.lines[1].detail == nil)

        let october = try #require(page.card("2026-10"))
        #expect(october.heading == "October")
        #expect(october.lines.map(\.title) == ["Result", "Savings & investing", "Own transfers", "Counted differently"])
        #expect(october.lines[2].amount == "+€300.00" && october.lines[2].detail == "€50.00 out, €350.00 in")
        #expect(october.lines[3].amount == "+€102.00" && october.lines[3].detail == "+€42.00 paid back, +€60.00 cash")
        #expect(october.lines[3].spoken == "Counted differently, plus €102.00, +€42.00 paid back, +€60.00 cash")
        #expect(october.onAccounts.title == "On the accounts" && october.onAccounts.amount == "+€665.00")
    }

    @Test func countedDifferentlyNamesOnlyItsNonZeroPartsAndCashIsReceiptsPlusCoveredCash() throws {
        let month = Self.month("2026-10-31", receiptAndCash: 9_000, coveredCash: -3_000, paypalTiming: -1_000)
        let page = try #require(Self.page(Self.projection(latest: Self.point("2026-12-02", total: nil),
                                                          months: ["2026-10": month])))
        let line = try #require(page.card("2026-10")?.lines.last)
        #expect(line.title == "Counted differently" && line.amount == "+€50.00")
        #expect(line.detail == "+€60.00 cash, −€10.00 PayPal, another month")
    }

    @Test func savingsPaidInAndOutOnlyWhenBothMoved() throws {
        let both = Self.month("2026-08-31", savings: 25_000, savingsOut: 25_000, savingsIn: 50_000)
        let oneWay = Self.month("2026-09-30", savings: -25_000, savingsOut: 25_000)
        let page = try #require(Self.page(Self.projection(latest: Self.point("2026-12-02", total: nil),
                                                          months: ["2026-08": both, "2026-09": oneWay])))
        #expect(page.card("2026-08")?.lines[1].detail == "€250.00 paid in, €500.00 paid out")
        #expect(page.card("2026-08")?.lines[1].amount == "+€250.00")
        #expect(page.card("2026-09")?.lines[1].detail == nil)
        #expect(page.card("2026-09")?.lines[1].amount == "−€250.00")
        #expect(page.showsInvestments)
    }

    @Test func fromAndToOnlyWhenBothEndsAreKnown() throws {
        let both = Self.month("2026-09-30", total: 685_000, opening: 618_500, booked: 66_500)
        let noOpening = Self.month("2026-10-31", total: 750_000, opening: nil, booked: 65_000)
        let noClosing = Self.month("2026-11-30", total: nil, opening: 750_000, booked: 64_700)
        let page = try #require(Self.page(Self.projection(latest: Self.point("2026-12-02", total: nil),
            months: ["2026-09": both, "2026-10": noOpening, "2026-11": noClosing])))
        #expect(page.card("2026-09")?.onAccounts.detail == "From €6,185.00 to €6,850.00")
        #expect(page.card("2026-10")?.onAccounts.detail == nil)
        #expect(page.card("2026-11")?.onAccounts.detail == nil)
        #expect(page.card("2026-11")?.onAccounts.amount == "+€647.00")
    }

    /// Review of 426d (#1): the ends come from balance anchors, "On the accounts" from the bookings; "From … to …" shows
    /// only while the two agree to the cent, so it never contradicts the line above it.
    @Test func fromAndToOnlyWhenTheEndsLieTheBookedChangeApart() throws {
        // Two anchors that disagree (statements that don't add up, or a break between them): €100 at the start, €50 at
        // the end, yet the bookings moved −€10.
        let conflicting = Self.month("2026-09-30", total: 5_000, opening: 10_000, booked: -1_000, result: -1_000)
        // One cent apart is a contradiction too.
        let centOff = Self.month("2026-10-31", total: 8_999, opening: 10_000, booked: -1_000, result: -1_000)
        // The control: the ends lie exactly the booked change apart.
        let consistent = Self.month("2026-11-30", total: 9_000, opening: 10_000, booked: -1_000, result: -1_000)
        // The running month is held to the same rule (the engine leaves bookings after today out of both, so this guards
        // against any other cause).
        let running = Self.month("2026-12-02", total: 9_000, opening: 10_000, booked: -1_500, result: -1_500)
        let months = ["2026-09": conflicting, "2026-10": centOff, "2026-11": consistent, "2026-12": running]
        let page = try #require(Self.page(Self.projection(latest: Self.point("2026-12-02", total: 9_000), months: months)))

        let september = try #require(page.card("2026-09")?.onAccounts)
        #expect(september.amount == "−€10.00" && september.detail == nil)
        #expect(september.spoken == "On the accounts, minus €10.00")
        #expect(page.card("2026-10")?.onAccounts.detail == nil)
        #expect(page.card("2026-11")?.onAccounts.detail == "From €100.00 to €90.00")
        #expect(page.card("2026-11")?.onAccounts.spoken == "On the accounts, minus €10.00, From €100.00 to €90.00")
        let december = try #require(page.card("2026-12"))
        #expect(december.heading == "December so far")
        #expect(december.onAccounts.amount == "−€15.00" && december.onAccounts.detail == nil)

        let german = try #require(Self.page(Self.projection(latest: Self.point("2026-12-02", total: 9_000), months: months),
                                            language: .german))
        #expect(german.card("2026-09")?.onAccounts.detail == nil)
        #expect(german.card("2026-11")?.onAccounts.detail == "Von 100,00\u{a0}€ auf 90,00\u{a0}€")
    }

    @Test func theRunningMonthIsSoFarAndALeftOutMonthSaysSo() throws {
        let page = try #require(Self.page(Self.allKnown(), months: [Self.dashboardMonth("2026-10", leftOut: true)]))
        #expect(page.card("2026-12")?.heading == "December so far")
        #expect(page.card("2026-10")?.heading == "October · Left out")
    }

    // MARK: - unavailable

    @Test func anEngineFailureIsTheUnavailableStateNeverAPartialCard() throws {
        var failed = Self.allKnown()
        failed["error"] = ["code": "reconciliationMismatch", "monthKey": "2026-10"]
        #expect(Self.page(failed) == nil)
        failed["error"] = ["code": "missingAccountId", "paymentId": "p1"]
        #expect(Self.page(failed) == nil)
        #expect(AccountsPage(nil, names: [:], months: [], savings: "S", ownTransfers: "O") == nil)
        #expect(Self.page(Self.projection(latest: Self.point("2026-12-02", total: nil), months: [:])) == nil)
    }

    // MARK: - the graph

    @Test func theTotalLinePartsAtAnUnknownMonthAndALeftOutOne() throws {
        let page = try #require(Self.page(Self.gaps(), months: [Self.dashboardMonth("2026-11", leftOut: true)]))
        #expect(page.chartMode == .total)
        let points = page.chart
        #expect(points.map(\.index) == [0, 1, 3, 5])
        #expect(points.map(\.segment) == [0, 0, 1, 2])
        #expect(points.map(\.value) == [5_000, 5_500, 6_500, 7_000])
        #expect(points.map(\.running) == [false, false, false, true])
        #expect(ChartStretches.segments(points).map { $0.points.map(\.index) } == [[0, 1], [3], [5]])
        #expect(page.axis.map(\.index) == [0, 1, 2, 3, 4, 5])
        #expect(page.spoken("2026-09") == "September 2026")
        #expect(page.spoken("2026-08") == "August 2026, €5,500")
    }

    @Test func theTotalLinePartsAtAnUnknownDayBetweenTwoMonthEnds() throws {
        var projection = Self.gaps()
        projection["absolutePoints"] = [["asOf": "2026-07-31", "totalCents": 500_000],
                                        ["asOf": "2026-08-14", "totalCents": NSNull()],
                                        ["asOf": "2026-08-31", "totalCents": 550_000],
                                        ["asOf": "2026-09-30", "totalCents": 600_000],
                                        ["asOf": "2026-10-31", "totalCents": 650_000],
                                        ["asOf": "2026-11-30", "totalCents": 680_000],
                                        ["asOf": "2026-12-02", "totalCents": 700_000]]
        let page = try #require(Self.page(projection))
        #expect(page.chart.map(\.segment) == [0, 1, 1, 1, 1, 1])
    }

    @Test func theChangeLineHasASignAndOnlyLeftOutMonthsPartIt() throws {
        let page = try #require(Self.page(Self.partial(), months: [Self.dashboardMonth("2026-10", leftOut: true)]))
        #expect(page.chartMode == .change)
        #expect(page.chart.map(\.index) == [0, 2, 3])
        #expect(page.chart.map(\.segment) == [0, 1, 1])
        #expect(page.spoken("2026-11") == "November 2026, plus €4,800")
        #expect(ChartReading.chip(page.chart[1], signed: true, language: .english).amount == "+€4,800.00")
    }

    // MARK: - the accounts at the month's end

    @Test func everyRowHasItsMonthsChangeKnownOrNot() throws {
        let page = try #require(Self.page(Self.partial()))
        let rows = try #require(page.accountsAt("2026-11")?.rows)
        #expect(rows.map(\.change) == ["+€524.00", "+€150.00", "−€27.00"])
        #expect(rows.map(\.balance) == ["€4,928.00", nil, nil])
        #expect(rows[0].spokenChange == "plus €524.00 in November")
        #expect(rows[0].source == .file(day: "2026-11-30") && rows[0].sourceLine == "From the file, 30 November")
        #expect(rows.map(\.name) == ["VR Bank", "Trade Republic", "Account"])
    }

    @Test func aTypedBalanceSaysItIsCountedOn() throws {
        let page = try #require(Self.page(Self.allKnown()))
        let rows = try #require(page.accountsAt("2026-11")?.rows)
        #expect(rows[1].source == .typed && rows[1].sourceLine == "Counted on from what you typed")
        #expect(rows[1].editsTypedBalance && !rows[0].editsTypedBalance)
    }

    /// Fix round 2 of 426d (#1): an account with a typed balance has the pen on its row whatever the row counts on: the
    /// bank's figure (a typed balance the file disagrees with is otherwise out of reach) or none.
    @Test func everyAccountWithATypedBalanceHasThePen() throws {
        let page = try #require(Self.page(Self.partial(), typedBalances: ["vr", "tr"]))
        let rows = try #require(page.accountsAt("2026-11")?.rows)
        #expect(rows[0].source == .file(day: "2026-11-30") && rows[0].balance == "€4,928.00")
        #expect(rows.map(\.editsTypedBalance) == [true, true, false])
        #expect(try #require(Self.page(Self.partial())?.accountsAt("2026-11")?.rows).allSatisfy { !$0.editsTypedBalance })
    }

    @Test func monthsStepAndOpenWhereTheyCan() throws {
        let page = try #require(Self.page(Self.allKnown()))
        #expect(page.opening("2026-10") == "2026-10")
        #expect(page.opening("2025-01") == "2026-12")
        #expect(page.month(after: "2026-10", by: 1) == "2026-11")
        #expect(page.month(after: "2026-12", by: 1) == nil)
        #expect(page.range == "Oct 2026 – Dec 2026")
    }

    // MARK: - cents

    /// With real cents the card's lines add up to its total as shown, and a few-cent part is never "+€0" (whole euros
    /// rounded 41.50 and 60.50 to 42 and 61, a euro more than the line they make up).
    @Test func theCardAndTheRowsShowCentsSoTheLinesAddUpToTheTotal() throws {
        let rows: [[String: Any]] = [Self.row("vr", balance: 492_830, change: 58_803, source: "bank", day: "2026-10-30"),
                                     Self.row("tr", balance: nil, change: 5, source: nil)]
        let october = Self.month("2026-10-31", count: 2, rows: rows, booked: 66_525, result: 51_325, savings: -25_000,
                                 own: 30_000, payback: 4_150, receiptAndCash: 6_050, ownOut: 5_000, ownIn: 35_000)
        let page = try #require(Self.page(Self.projection(latest: Self.point("2026-12-02", total: nil),
                                                          months: ["2026-10": october])))
        let card = try #require(page.card("2026-10"))
        let differently = try #require(card.lines.last)
        #expect(differently.amount == "+€102.00" && differently.detail == "+€41.50 paid back, +€60.50 cash")
        #expect(card.lines.map(\.amount) == ["+€513.25", "−€250.00", "+€300.00", "+€102.00"])
        #expect(card.onAccounts.amount == "+€665.25")
        #expect(card.lines.map { Self.cents($0.amount) }.reduce(0, +) == Self.cents(card.onAccounts.amount))
        #expect(Self.cents("+€41.50") + Self.cents("+€60.50") == Self.cents(differently.amount))

        let shown = try #require(page.accountsAt("2026-10")?.rows)
        #expect(shown.map(\.balance) == ["€4,928.30", nil])
        #expect(shown.map(\.change) == ["+€588.03", "+€0.05"])
        #expect(shown[1].spokenChange == "plus €0.05 in October")

        let german = try #require(Self.page(Self.projection(latest: Self.point("2026-12-02", total: nil),
                                                            months: ["2026-10": october]), language: .german))
        #expect(german.card("2026-10")?.lines.last?.detail == "+41,50\u{a0}€ zurückgezahlt, +60,50\u{a0}€ Bargeld")
        #expect(german.card("2026-10")?.onAccounts.amount == "+665,25\u{a0}€")
    }

    /// An English amount as shown ("+€1,234.56", "−€250.00") back in cents.
    private static func cents(_ shown: String) -> Int {
        let negative = shown.hasPrefix("−")
        let digits = shown.filter(\.isNumber)
        return (Int(digits) ?? 0) * (negative ? -1 : 1)
    }

    // MARK: - German

    @Test func germanWords() throws {
        let page = try #require(Self.page(Self.allKnown(), language: .german))
        #expect(page.header == AccountsPage.Header(amount: "9.105\u{a0}€", caption: "am 2. Dezember"))
        let october = try #require(page.card("2026-10"))
        #expect(october.lines[2].detail == "50,00\u{a0}€ raus, 350,00\u{a0}€ rein")
        #expect(october.lines[3].title == "Anders gezählt")
        #expect(october.lines[3].detail == "+42,00\u{a0}€ zurückgezahlt, +60,00\u{a0}€ Bargeld")
        #expect(october.onAccounts.title == "Auf den Konten")
        #expect(october.onAccounts.detail == "Von 6.185,00\u{a0}€ auf 6.850,00\u{a0}€")
        #expect(page.accountsAt("2026-10")?.rows.map(\.balance) == ["4.928,00\u{a0}€", "1.860,00\u{a0}€", "62,00\u{a0}€"])
        let rows = try #require(page.accountsAt("2026-10"))
        #expect(rows.heading == "Konten am 31. Oktober")
        #expect(rows.rows[0].sourceLine == "Aus der Datei, 30. Oktober")
        #expect(rows.rows[1].sourceLine == "Weitergezählt ab deiner Eingabe")

        let partial = try #require(Self.page(Self.partial(), language: .german))
        #expect(partial.header.caption == "seit April")
        #expect(partial.accountsAt("2026-11")?.heading == "Konten am 30. November, 1 von 3 bekannt")
        #expect(partial.accountsAt("2026-11")?.rows[1].sourceLine == "Kontostand unbekannt")
        #expect(partial.numbersRow("2026-11").total == "—")
        #expect(partial.numbersRow("2026-11").caption == "1 von 3 bekannt")
        #expect(partial.numbersRow("2026-11").change == "+647\u{a0}€ im November")
    }

    // MARK: - made-up projections

    private static func page(_ projection: [String: Any], months: [Month] = [], typedBalances: Set<String> = [],
                             language: AppLanguage = .english) -> AccountsPage? {
        let data = try? JSONSerialization.data(withJSONObject: projection)
        let accounts = data.flatMap { try? JSONDecoder().decode(AccountsProjection.self, from: $0) }
        let savings = language == .german ? "Sparen & Anlegen" : "Savings & investing"
        let own = language == .german ? "Eigene Umbuchungen" : "Own transfers"
        return AccountsPage(accounts, names: ["vr": "VR Bank", "tr": "Trade Republic"], typedBalances: typedBalances,
                            months: months, savings: savings, ownTransfers: own, language: language)
    }

    private static func dashboardMonth(_ key: String, leftOut: Bool) -> Month {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        let json = """
            {"key": "\(key)", "label": "\(key)", "short": "\(key)", "year": \(parts[0]), "month": \(parts[1]),
             "days": 30, "partial": false, "coverage": "\(leftOut ? "leftOut" : "normal")"}
            """
        return try! JSONDecoder().decode(Month.self, from: Data(json.utf8))
    }

    private static func row(_ id: String, balance: Int?, change: Int, source: String?, day: String? = nil) -> [String: Any] {
        ["accountId": id, "balanceCents": balance ?? NSNull(), "changeCents": change, "source": source ?? NSNull(),
         "sourceDay": day ?? NSNull()]
    }

    private static func point(_ asOf: String, total: Int?, known: Int = 1, count: Int = 3,
                              rows: [[String: Any]] = []) -> [String: Any] {
        ["asOf": asOf, "knownCount": known, "accountCount": count, "totalCents": total ?? NSNull(), "rows": rows]
    }

    private static func month(_ asOf: String, known: Int = 1, count: Int = 1, total: Int? = nil, opening: Int? = nil,
                              rows: [[String: Any]] = [], sinceStart: Int = 0, booked: Int = 0, result: Int = 0,
                              savings: Int = 0, own: Int = 0, payback: Int = 0, receiptAndCash: Int = 0,
                              coveredCash: Int = 0, paypalTiming: Int = 0, savingsOut: Int = 0, savingsIn: Int = 0,
                              ownOut: Int = 0, ownIn: Int = 0) -> [String: Any] {
        ["asOf": asOf, "knownCount": known, "accountCount": count, "totalCents": total ?? NSNull(), "rows": rows,
         "openingCents": opening ?? NSNull(), "changeSinceStartCents": sinceStart, "bookedChangeCents": booked,
         "resultCents": result, "savingsAndInvestingCents": savings, "ownTransfersCents": own,
         "paybackAdjustmentCents": payback, "receiptAndCashEntriesCents": receiptAndCash,
         "coveredCashCents": coveredCash, "paypalFoldingTimingCents": paypalTiming,
         "savingsAndInvestingOutCents": savingsOut, "savingsAndInvestingInCents": savingsIn,
         "ownTransfersOutCents": ownOut, "ownTransfersInCents": ownIn, "notCountedGrossCents": 0]
    }

    private static func projection(latest: [String: Any], months: [String: [String: Any]],
                                   absolute: [(String, Int?)] = [], change: [(String, Int)] = []) -> [String: Any] {
        ["latest": latest, "months": months,
         "absolutePoints": absolute.map { ["asOf": $0.0, "totalCents": $0.1 ?? NSNull()] as [String: Any] },
         "changePoints": change.map { ["asOf": $0.0, "changeSinceStartCents": $0.1] as [String: Any] },
         "transfersByMonth": [String: Any]()]
    }

    /// Three accounts, all known (VR Bank from its file, Trade Republic typed, PayPal typed), October to today.
    private static func allKnown() -> [String: Any] {
        func rows(_ vr: Int, _ tr: Int, _ paypal: Int, day: String) -> [[String: Any]] {
            [row("vr", balance: vr, change: 58_800, source: "bank", day: day),
             row("tr", balance: tr, change: 5_000, source: "typed"),
             row("pp", balance: paypal, change: 2_700, source: "typed")]
        }
        let october = month("2026-10-31", known: 3, count: 3, total: 685_000, opening: 618_500,
                            rows: rows(492_800, 186_000, 6_200, day: "2026-10-30"), booked: 66_500, result: 51_300,
                            savings: -25_000, own: 30_000, payback: 4_200, receiptAndCash: 6_000, savingsOut: 25_000,
                            ownOut: 5_000, ownIn: 35_000)
        let november = month("2026-11-30", known: 3, count: 3, total: 749_700, opening: 685_000,
                             rows: rows(545_200, 201_000, 3_500, day: "2026-11-30"), booked: 64_700, result: 89_700,
                             savings: -25_000, savingsOut: 25_000)
        let december = month("2026-12-02", known: 3, count: 3, total: 910_500, opening: 749_700,
                             rows: rows(700_000, 201_000, 9_500, day: "2026-12-02"), booked: 160_800, result: 160_800)
        return projection(latest: point("2026-12-02", total: 910_500, known: 3, count: 3),
                          months: ["2026-10": october, "2026-11": november, "2026-12": december],
                          absolute: [("2026-10-31", 685_000), ("2026-11-30", 749_700), ("2026-12-02", 910_500)],
                          change: [("2026-10-31", 66_500), ("2026-11-30", 131_200), ("2026-12-02", 292_000)])
    }

    /// One of three known (draft 02): April to today, the change since April on the line.
    private static func partial() -> [String: Any] {
        let november = month("2026-11-30", known: 1, count: 3, total: nil, opening: nil,
                             rows: [row("vr", balance: 492_800, change: 52_400, source: "bank", day: "2026-11-30"),
                                    row("tr", balance: nil, change: 15_000, source: nil),
                                    row("pp", balance: nil, change: -2_700, source: nil)],
                             sinceStart: 480_000, booked: 64_700, result: 89_700, savings: -25_000, savingsOut: 25_000)
        return projection(latest: point("2026-12-02", total: nil),
                          months: ["2026-04": month("2026-04-30", sinceStart: 50_000),
                                   "2026-10": month("2026-10-31", sinceStart: 415_300),
                                   "2026-11": november,
                                   "2026-12": month("2026-12-02", sinceStart: 492_500)],
                          change: [("2026-04-30", 50_000), ("2026-10-31", 415_300), ("2026-11-30", 480_000),
                                   ("2026-12-02", 492_500)])
    }

    /// Every month known but September (a break), July to today; November is left out in the test that says so.
    private static func gaps() -> [String: Any] {
        let keys = ["2026-07": "2026-07-31", "2026-08": "2026-08-31", "2026-09": "2026-09-30", "2026-10": "2026-10-31",
                    "2026-11": "2026-11-30", "2026-12": "2026-12-02"]
        let totals: [String: Int?] = ["2026-07-31": 500_000, "2026-08-31": 550_000, "2026-09-30": nil,
                                      "2026-10-31": 650_000, "2026-11-30": 680_000, "2026-12-02": 700_000]
        var months: [String: [String: Any]] = [:]
        for (key, asOf) in keys { months[key] = month(asOf, total: totals[asOf] ?? nil) }
        return projection(latest: point("2026-12-02", total: 700_000, known: 3, count: 3), months: months,
                          absolute: totals.sorted { $0.key < $1.key }.map { ($0.key, $0.value) })
    }
}
