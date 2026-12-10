import Foundation
import Testing
@testable import Aresium

/// Brief 425: payments not in euros (the engine's `uncountedCurrency`, aresium PR 6) count in no euro number, have a row
/// of their own under "Not counted" with each currency's sum in that currency, and show their own currency wherever one
/// payment's amount stands. Made-up payments and accounts only; the engine's own reading, sorting and counting.
@MainActor
@Suite(.serialized)
struct ForeignCurrencyTests {
    private static let account = "DE02120300000000202051"                                         // made-up test account
    private static let space = "\u{a0}"                                       // Foundation's space between code and number

    /// A VR Bank file whose rows each carry their own currency, then `more` rows as `line` writes them.
    private static func bank(_ rows: [(String, String, String, Int, String)], more: [String] = []) -> ImportFile {
        var lines = ["IBAN Auftragskonto;Buchungstag;Valutadatum;Name Zahlungsbeteiligter;Buchungstext;Verwendungszweck;Betrag;Währung;Soll/Haben;Saldo nach Buchung"]
        for (day, who, text, cents, currency) in rows {
            let amount = String(format: "%d,%02d", abs(cents) / 100, abs(cents) % 100)
            lines.append(line(day, who, text, amount: amount, debit: cents < 0, currency: currency))
        }
        return ImportFile(name: "fictional-2051.csv", data: Data(((lines + more).joined(separator: "\n") + "\n").utf8))
    }

    /// One row of that file, with its amount as the bank writes it, without a sign ("1,2344").
    private static func line(_ day: String, _ who: String, _ text: String, amount: String, debit: Bool,
                             currency: String) -> String {
        "\(account);\(day);\(day);\(who);Kartenzahlung;\(text);\(amount);\(currency);\(debit ? "S" : "H");"
    }

    /// An exact decimal ("-120.5"), as the sums hold them.
    private static func decimal(_ text: String) -> Decimal { Decimal(string: text, locale: Locale(identifier: "en_US_POSIX"))! }

    private static func euros(_ rows: [(String, String, String, Int)]) -> [(String, String, String, Int, String)] {
        rows.map { ($0.0, $0.1, $0.2, $0.3, "EUR") }
    }

    private static let october = euros([("01.10.2026", "Fiktiv Werke GmbH", "Gehalt", 240_000),
                                        ("05.10.2026", "REWE Markt GmbH", "REWE", -9_000),
                                        ("12.10.2026", "Fiktiv Hausverwaltung", "Miete", -70_000)])
    /// A trip: two payments in Swiss francs (CHF 120.50 together), one in US dollars and its partial refund.
    private static let trip = [("03.10.2026", "Fiktiv Bergbahnen AG", "Tageskarte", -8_640, "CHF"),
                               ("05.10.2026", "Fiktiv Berghuette", "Mittagessen", -3_410, "CHF"),
                               ("08.10.2026", "Fictional Diner", "Card payment", -2_375, "USD"),
                               ("09.10.2026", "Fictional Diner", "Refund", 875, "USD")]

    private func store(_ rows: [(String, String, String, Int, String)], more: [String] = [],
                       chosen: [String] = ["groceries", "salary", "rent"]) async throws -> DashboardStore {
        let phone = try await PhoneCountingTests.backend(chosen: chosen)
        _ = try await phone.importFiles([Self.bank(rows, more: more)])
        let store = DashboardStore(phone: phone)
        await store.reload()
        return store
    }

    // MARK: the mark

    @Test func theMarkIsReadLeniently() async throws {
        let dashboard = try #require(try await store(Self.october + Self.trip).dashboard)
        let marked = dashboard.transactions.filter(\.isForeignCurrency)
        #expect(marked.map { $0.uncountedCurrency?.code ?? "" }.sorted() == ["CHF", "CHF", "USD", "USD"])
        #expect(marked.allSatisfy { $0.categoriesIn.isEmpty && $0.incomeBuckets.isEmpty && $0.coveredBy == nil },
                "on no side")
        #expect(marked.first { $0.place.contains("Bergbahnen") }?.amount == -86.4, "its own amount, not converted")

        let payment = try #require(dashboard.transactions.first { $0.place.contains("REWE") })
        var json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(payment)) as? [String: Any])
        #expect(json["uncountedCurrency"] == nil, "a payment in euros writes no mark")
        func decoded(_ value: Any?) throws -> Transaction {
            json["uncountedCurrency"] = value
            return try JSONDecoder().decode(Transaction.self, from: JSONSerialization.data(withJSONObject: json))
        }
        let missing = try decoded(nil), null = try decoded(NSNull()), franc = try decoded("CHF")
        let unknown = try decoded("Franken")
        #expect(missing.uncountedCurrency == nil && !missing.isForeignCurrency, "missing: euros")
        #expect(null.uncountedCurrency == nil && !null.isForeignCurrency, "null: euros")
        #expect(franc.uncountedCurrency?.code == "CHF" && franc.isForeignCurrency)
        #expect(unknown.uncountedCurrency?.code == "Franken" && unknown.isForeignCurrency, "an unknown code is kept as it came")
        // A value that is no text (the engine always writes text) is no reason to fail: still not in euros, under "?".
        let odds: [Any] = [123, true, ["CHF"], ["code": "CHF"]]
        for odd in odds {
            let payment = try decoded(odd)
            #expect(payment.uncountedCurrency?.code == CurrencyMark.unreadable && payment.isForeignCurrency, "\(odd)")
        }
        // Going back to the engine (fixed costs, the average) keeps it, as text, so the engine leaves it out there too.
        let again = try JSONDecoder().decode(Transaction.self, from: JSONEncoder().encode(franc))
        #expect(again.uncountedCurrency?.code == "CHF")
        let back = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(try decoded(123))) as? [String: Any])
        #expect(back["uncountedCurrency"] as? String == "?")

        // In the whole dashboard: one payment's odd mark fails nothing; it is still the Foreign currency row's, under "?".
        let francs = try #require(marked.first { $0.place.contains("Bergbahnen") })
        var whole = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(dashboard)) as? [String: Any])
        var rows = try #require(whole["transactions"] as? [[String: Any]])
        let index = try #require(rows.firstIndex { $0["id"] as? String == francs.id })
        rows[index]["uncountedCurrency"] = 123
        whole["transactions"] = rows
        let read = try Dashboard.decode(JSONSerialization.data(withJSONObject: whole))
        #expect(read.transactions.count == dashboard.transactions.count)
        let unreadable = try #require(read.transactions.first { $0.id == francs.id })
        #expect(unreadable.isForeignCurrency && !unreadable.isNotCounted(read.transferNames))
        #expect(ForeignCurrencyRow(payments: read.transactions)?.sums.map { $0.text(language: .english) }
                == ["86.40\(Self.space)?", "CHF\(Self.space)34.10", "USD\(Self.space)15.00"])
        #expect(PaybackWording.rowAmount(unreadable, language: .german) == "−86,40\(Self.space)?")
    }

    // MARK: the row under Not counted

    @Test func theRowSumsEachCurrencyInItsOwn() async throws {
        let store = try await store(Self.october + Self.trip + Self.euros([("05.09.2026", "REWE Markt GmbH", "REWE", -8_000)]))
        let row = try #require(store.foreignCurrency(month: "2026-10"))
        #expect(row.sums == [.init(code: "CHF", amount: Self.decimal("-120.5")), .init(code: "USD", amount: -15)])
        #expect(row.sums.map { $0.text(language: .english) } == ["CHF\(Self.space)120.50", "USD\(Self.space)15.00"])
        #expect(row.sums.map { $0.text(language: .german) } == ["120,50\(Self.space)CHF", "15,00\(Self.space)USD"])
        #expect(ForeignCurrencyRow.title(language: .english) == "Foreign currency"
                && ForeignCurrencyRow.title(language: .german) == "Fremdwährung")
        #expect(ForeignCurrencyRow.caption(language: .english) == "Not in euros, so in no total"
                && ForeignCurrencyRow.caption(language: .german) == "Nicht in Euro, daher in keiner Summe")
        #expect(store.foreignCurrency(month: "2026-09") == nil, "only in months with such payments")
        #expect(store.notCounted(month: "2026-10").isEmpty, "not in the two categories' rows")

        // More came in than went out: the sum says so.
        let refund = ForeignCurrencyRow.Sum(code: "CHF", amount: 20)
        #expect(refund.text(language: .english) == "+CHF\(Self.space)20.00" && refund.text(language: .german) == "+20,00\(Self.space)CHF")
    }

    /// The bank reader takes any amount, and the rows of every month are built at once: a huge payment must neither trap
    /// (that would crash the app on every month's page, not only its own) nor lose a digit, and a currency keeps all its
    /// decimals (the Chilean UF has four).
    @Test func theSumsTakeAnyAmountAndKeepEveryDecimal() async throws {
        let store = try await store(Self.october, more: [
            Self.line("03.09.2026", "Fiktiv Treuhand AG", "Anzahlung", amount: "10000000000000000,00", debit: true, currency: "CHF"),
            Self.line("04.09.2026", "Fiktiv Treuhand AG", "Anzahlung", amount: "10000000000000000,00", debit: true, currency: "CHF"),
            Self.line("05.09.2026", "Fiktiv Notaria", "Arancel", amount: "1,2344", debit: true, currency: "CLF")])
        #expect(store.foreignCurrency(month: "2026-10") == nil, "another month's page builds them all")
        let row = try #require(store.foreignCurrency(month: "2026-09"))
        #expect(row.sums == [.init(code: "CHF", amount: Self.decimal("-20000000000000000")),
                             .init(code: "CLF", amount: Self.decimal("-1.2344"))])
        #expect(row.sums.map { $0.text(language: .english) }
                == ["CHF\(Self.space)20,000,000,000,000,000.00", "CLF\(Self.space)1.2344"])
        #expect(row.sums.map { $0.text(language: .german) }
                == ["20.000.000.000.000.000,00\(Self.space)CHF", "1,2344\(Self.space)CLF"])
        // Beyond what a Decimal reads (no bank writes it): that currency's sum says it is no number, and nothing traps.
        #expect(ForeignMoney.decimal(1e200).isNaN && ForeignMoney.decimal(-86.4) == Self.decimal("-86.4"))
        let huge = ForeignCurrencyRow.Sum(code: "CHF", amount: ForeignMoney.decimal(-1e200) + ForeignMoney.decimal(-86.4))
        #expect(huge.amount.isNaN && huge.text(language: .english).contains("NaN"))
    }

    @Test func theRowOpensAListOfThemAll() async throws {
        let store = try await store(Self.october + Self.trip)
        for side in DashboardSide.allCases {
            let route = store.foreignCurrencyRoute(month: "2026-10", side: side)
            #expect(route.foreignCurrency && route.side == side)
            let list = store.paymentList(route)
            #expect(list.rows.map(\.transaction.amount) == [-86.4, -34.1, -23.75, 8.75], "out and in, oldest first")
            #expect(list.rows.allSatisfy { $0.transaction.isForeignCurrency } && !list.canSum, "nothing adds up")
            #expect(!store.offersSelection(on: route), "several categories and currencies: each changes on its own page")
            #expect(!route.isSameList(as: DashboardRoute(category: "", side: side, month: "2026-10")))
        }
        let row = try #require(store.paymentList(store.foreignCurrencyRoute(month: "2026-10", side: .expenses)).rows.first)
        #expect(row.transaction.foreignLine(language: .english) == "Not sorted · VR Bank ••2051")
        #expect(row.transaction.foreignLine(language: .german) == "Nicht sortiert · VR Bank ••2051")
    }

    // MARK: no euro number has them

    /// One CHF payment that comes every month, one that does not, and one moved to Own transfers: every euro number is
    /// the same as without them.
    @Test func noEuroTotalHasThem() async throws {
        let months = (6...10).map { String(format: "%02d", $0) }
        let ordinary = Self.euros(months.flatMap { month in
            [("01.\(month).2026", "Fiktiv Werke GmbH", "Gehalt", 240_000), ("05.\(month).2026", "REWE Markt GmbH", "REWE", -8_000),
             ("12.\(month).2026", "Fiktiv Hausverwaltung", "Miete", -70_000),
             ("02.\(month).2026", "Tagesgeld", "Umbuchung", -40_000)]
        })
        let francs = months.map { ("20.\($0).2026", "Fiktiv Streaming AG", "Abo", -1_290, "CHF") }
            + [("03.10.2026", "Fiktiv Bergbahnen AG", "Tageskarte", -8_640, "CHF"),
               ("04.10.2026", "Fiktiv Wechselstube", "Umbuchung", -50_000, "CHF")]
        let with = try await store(ordinary + francs), without = try await store(ordinary)
        // The franc transfer moved to Own transfers, where its category's row must still not add it.
        let moved = try #require(with.dashboard?.transactions.first { $0.place.contains("Wechselstube") })
        _ = try await with.phone?.switchCategory(id: moved.id, to: "Own transfers")
        await with.reload()

        let a = try #require(with.dashboard), b = try #require(without.dashboard)
        #expect(a.transactions.filter(\.isForeignCurrency).count == 7)
        #expect(a.transactions.first { $0.id == moved.id }?.categoryName == "Own transfers")
        #expect(a.total.expense == b.total.expense && a.total.income == b.total.income)
        for month in months.map({ "2026-\($0)" }) {
            let x = try #require(a.byMonth[month]), y = try #require(b.byMonth[month])
            #expect(x.expense == y.expense && x.income == y.income)
            #expect(x.dayExpense == y.dayExpense && x.dayIncome == y.dayIncome)
            #expect(x.totals.categories.map(\.total) == y.totals.categories.map(\.total))
            #expect(x.totals.incomeBuckets.map(\.total) == y.totals.incomeBuckets.map(\.total))
            #expect(with.notCounted(month: month).map(\.amount) == without.notCounted(month: month).map(\.amount),
                    "Own transfers' row has only the euro transfers")
            for category in a.categories {
                // nil: Own transfers' and Savings' lists under Not counted.
                for side in [nil] + DashboardSide.allCases.map(Optional.some) {
                    #expect(!with.transactions(category: category.name, month: month, side: side)
                        .contains { $0.transaction.isForeignCurrency }, "no category's list or its sums")
                }
            }
        }
        #expect(with.foreignCurrency(month: "2026-10")?.sums == [.init(code: "CHF", amount: Self.decimal("-599.3"))])
        for side in DashboardSide.allCases {
            #expect(with.monthlyAverage(side: side) == without.monthlyAverage(side: side))
            let fixed = try #require(with.fixedCosts(side: side)), plain = try #require(without.fixedCosts(side: side))
            #expect(fixed.running.map(\.cents) == plain.running.map(\.cents) && fixed.monthlyCents == plain.monthlyCents,
                    "the monthly francs are no fixed cost")
        }
        // The names' sums (their pages and the search) and the quick sort's cards.
        let counted = try #require(a.nameGroups).filter { !$0.value.allRows.isEmpty }, expected = try #require(b.nameGroups)
        #expect(Set(counted.keys) == Set(expected.keys))
        for (key, group) in counted {
            #expect(group.amounts == expected[key]?.amounts && group.notCountedAmounts == expected[key]?.notCountedAmounts)
            #expect(!group.allRows.contains { $0.isForeignCurrency })
        }
        #expect(QuickSort.groups(in: a).map(\.cents) == QuickSort.groups(in: b).map(\.cents))
        #expect(!QuickSort.groups(in: a).contains { $0.ids.contains { id in a.transactions.contains { $0.id == id && $0.isForeignCurrency } } })
        // The widget's numbers.
        let widget = try #require(WidgetSnapshot(dashboard: a)), plain = try #require(WidgetSnapshot(dashboard: b))
        #expect(widget.expense == plain.expense && widget.dayExpenseRunning == plain.dayExpenseRunning)
        // Not sorted is listed there with the francs' payments in it, at €0.
        let totals = Dictionary(plain.categories.map { ($0.name, $0.total) }, uniquingKeysWith: +)
        #expect(widget.categories.allSatisfy { $0.total == totals[$0.name] ?? 0 })
    }

    /// The fixed costs take their newest day from the bank's payments; one not in euros two months later must not make the
    /// rent look ended. Nor may it stretch the average's months: with the test's day (30 Oct, October partial) November
    /// and December are whole months, only of that payment, and would count as months of no money. This needs the mark to
    /// go back to the engine with the dashboard.
    @Test func aLaterPaymentAbroadChangesNoFixedCostOrAverage() async throws {
        let months = (6...10).map { String(format: "%02d", $0) }
        let ordinary = Self.euros(months.flatMap { month in
            [("01.\(month).2026", "Fiktiv Werke GmbH", "Gehalt", 240_000),
             ("12.\(month).2026", "Fiktiv Hausverwaltung", "Miete", -70_000)]
        })
        let with = try await store(ordinary + [("15.12.2026", "Fiktiv Bergbahnen AG", "Tageskarte", -8_640, "CHF")])
        let without = try await store(ordinary)
        for side in DashboardSide.allCases {
            let fixed = try #require(with.fixedCosts(side: side)), plain = try #require(without.fixedCosts(side: side))
            #expect(!plain.running.isEmpty && fixed.running.map(\.cents) == plain.running.map(\.cents))
            #expect(fixed.ended.map(\.cents) == plain.ended.map(\.cents) && fixed.monthlyCents == plain.monthlyCents)
            let average = try #require(with.monthlyAverage(side: side))
            #expect(average == without.monthlyAverage(side: side))
            #expect(average.count == 4 && average.first == "2026-06" && average.last == "2026-09", "June to September")
        }
        let whole = try #require(with.dashboard).months.filter { !$0.partial }.map(\.key)
        #expect(Array(whole.suffix(2)) == ["2026-11", "2026-12"], "the francs' months are there, and whole")
    }

    // MARK: one payment's amount

    @Test func onePaymentShowsItsOwnCurrencyInBothLanguages() async throws {
        #expect(ForeignMoney.payment(-120.5, currency: "CHF", language: .english) == "−CHF\(Self.space)120.50")
        #expect(ForeignMoney.payment(-120.5, currency: "CHF", language: .german) == "−120,50\(Self.space)CHF")
        #expect(ForeignMoney.payment(15, currency: "USD", language: .english) == "+USD\(Self.space)15.00")
        #expect(ForeignMoney.payment(15, currency: "USD", language: .german) == "+15,00\(Self.space)USD", "never \"$\"")
        #expect(ForeignMoney.payment(-1234.5, currency: "chf", language: .german) == "−1.234,50\(Self.space)CHF")
        #expect(ForeignMoney.payment(-1234, currency: "JPY", language: .english) == "−JPY\(Self.space)1,234")
        // Euros as ever, without a sign for the currency.
        for language in [AppLanguage.english, .german] {
            #expect(ForeignMoney.payment(-12.4, currency: nil, language: language) == Money.transaction(-12.4, language: language))
            #expect(ForeignMoney.payment(-12.4, currency: "EUR", language: language) == Money.transaction(-12.4, language: language))
        }
        // Text that is no code is kept; no code at all is the sign for a currency not given.
        #expect(ForeignMoney.amount(86.4, code: "Franken", language: .german) == "86,40\(Self.space)Franken")
        #expect(ForeignMoney.amount(86.4, code: " ", language: .english) == "86.40\(Self.space)¤")
        #expect(ForeignMoney.key(" chf ") == "CHF" && ForeignMoney.key("Franken") == "Franken")

        // A list's row and the payment's page.
        let store = try await store(Self.october + Self.trip)
        let payment = try #require(store.dashboard?.transactions.first { $0.place.contains("Bergbahnen") })
        #expect(PaybackWording.rowAmount(payment, language: .english) == "−CHF\(Self.space)86.40")
        #expect(PaybackWording.rowAmount(payment, language: .german) == "−86,40\(Self.space)CHF")
        let page = store.transactionDetailStore(for: payment)
        await page.load()
        let detail = try #require(page.detail)
        #expect(detail.currency == "CHF" && detail.amount == -86.4)
        #expect(detail.signedAmount == ForeignMoney.payment(-86.4, currency: "CHF"))
    }

    // MARK: its category

    @Test func itsCategoryChangesAndItStillCountsNowhere() async throws {
        let store = try await store(Self.october + Self.trip)
        let before = try #require(store.dashboard)
        let payment = try #require(before.transactions.first { $0.place.contains("Bergbahnen") })
        let page = store.transactionDetailStore(for: payment)
        await page.load()
        #expect(page.countsOnNoSide, "its amount in ink, as Own transfers'")
        page.beginRecategorisation(mode: .add)
        #expect(page.picks.mode == .switchCategory && !page.offersAdd, "a category added beside it would show nothing")
        page.select("Groceries")
        await page.save()
        #expect(page.saveError == nil)
        await store.reload()

        let after = try #require(store.dashboard)
        let moved = try #require(after.transactions.first { $0.id == payment.id })
        #expect(moved.categoryName == "Groceries" && moved.uncountedCurrency?.code == "CHF")
        #expect(moved.categoriesIn.isEmpty && moved.incomeBuckets.isEmpty, "on no side still")
        #expect(after.byMonth["2026-10"]?.expense == before.byMonth["2026-10"]?.expense)
        #expect(after.byMonth["2026-10"]?.totals.categories.map(\.total) == before.byMonth["2026-10"]?.totals.categories.map(\.total))
        #expect(store.foreignCurrency(month: "2026-10")?.sums.first?.amount == Self.decimal("-120.5"))
        #expect(store.paymentList(store.foreignCurrencyRoute(month: "2026-10", side: .expenses)).rows
            .first { $0.id == payment.id }?.transaction.foreignLine(language: .english) == "Groceries · VR Bank ••2051")
    }
}
