import Foundation
import SwiftUI
import Testing
@testable import Aresium

/// Brief 390: the months of the layout Numbers, their bars, and the same totals in every layout. Made-up payments, read and
/// counted by the engine; today is 2026-10-30 in the tests' backend.
@MainActor
@Suite(.serialized)
struct ResultMonthsTests {
    private static let job = "Fiktiv Werke GmbH", shop = "REWE Markt GmbH"

    private func store(_ rows: [(String, String, String, Int)], chosen: [String] = ["groceries", "salary"]) async throws -> DashboardStore {
        let phone = try await PhoneCountingTests.backend(chosen: chosen)
        _ = try await phone.importFiles([PhoneTest.vrBank(rows)])
        let store = DashboardStore(phone: phone)
        await store.reload()
        return store
    }

    // MARK: the months

    @Test func everyMonthNewestFirstByYear() async throws {
        let store = try await store([("03.11.2025", Self.job, "Gehalt", 100_000), ("05.12.2025", Self.shop, "REWE", -30_000),
                                     ("05.02.2026", Self.shop, "REWE", -4_000), ("01.09.2026", Self.job, "Gehalt", 120_000),
                                     ("08.10.2026", Self.shop, "REWE", -4_250), ("21.10.2026", Self.shop, "REWE", -1_000)])
        let months = try #require(store.resultMonths)
        #expect(months.years.map(\.year) == [2026, 2025])
        #expect(months.years.map(\.hasHeading) == [false, true], "the newest year needs no heading")
        #expect(months.years[0].rows.map(\.month) == ["2026-10", "2026-09", "2026-08", "2026-07", "2026-06", "2026-05",
                                                      "2026-04", "2026-03", "2026-02", "2026-01"])
        #expect(months.years[1].rows.map(\.month) == ["2025-12", "2025-11"])
        #expect(months.years.flatMap(\.rows).map(\.month) == store.dashboard?.months.reversed().map(\.key))
        // A month without payments between two others is there, at €0.
        #expect(months.years[0].rows.map(\.result.value) == [-52.5, 1_200, 0, 0, 0, 0, 0, 0, -40, 0])
        #expect(months.years[1].rows.map(\.result.value) == [-300, 1_000])
        // The running month only: it is first, has its newest payment's day, and is not part of the scale.
        #expect(months.years.flatMap(\.rows).map(\.running) == [true] + Array(repeating: false, count: 11))
        #expect(months.lastPayment == "2026-10-21")
        #expect(months.scale.gain == 1_200 && months.scale.loss == 300)
        // The same list is kept while the dashboard is.
        #expect(store.resultMonths == months)
    }

    @Test func theRunningMonthWithoutABankPayment() async throws {
        // Nothing of October yet: September is the newest month and no month runs.
        let past = try await store([("01.09.2026", Self.job, "Gehalt", 120_000)])
        let months = try #require(past.resultMonths)
        #expect(months.years.flatMap(\.rows).map(\.running) == [false] && months.lastPayment == nil)
        // Only cash of October: it runs, but no bank payment says until when.
        let phone = try #require(past.phone)
        let entry = CashEntryModel(direction: .out, phone: phone)
        entry.amountText = "12,00"
        entry.date = try #require(ReceiptDay.date("2026-10-20"))
        _ = await entry.save()
        await past.reload()
        let running = try #require(past.resultMonths)
        #expect(running.years.flatMap(\.rows).first.map { $0.month == "2026-10" && $0.running } == true)
        #expect(running.lastPayment == nil)
        #expect(ResultWording.caption(running: true, lastPayment: nil, language: .english) == "Result so far")
    }

    @Test func oneMonthOnly() async throws {
        let store = try await store([("08.10.2026", Self.shop, "REWE", -4_250)])
        let months = try #require(store.resultMonths)
        #expect(months.years.count == 1 && months.years[0].rows.count == 1 && !months.years[0].hasHeading)
        #expect(months.years[0].rows[0].running)
        #expect(months.scale.gain == 0 && months.scale.loss == 0, "the running month sets no scale")
        #expect(store.currentMonth?.key == "2026-10" && store.result(.current)?.value == -42.5)
    }

    @Test func nothingLoadedAndNothingThere() async throws {
        let phone = try await PhoneCountingTests.backend(chosen: ["groceries"])
        let store = DashboardStore(phone: phone)
        #expect(store.resultMonths == nil && store.result(.current) == nil && store.result(.overview) == nil)
        await store.reload()
        #expect(store.resultMonths?.isEmpty == true && store.currentMonth == nil && store.result(.current) == nil)
    }

    /// Own transfers count on neither side: the month is €0, has no bar, and Graph's line stays away as before.
    @Test func aMonthWithTransfersOnly() async throws {
        let store = try await store([("01.08.2026", Self.job, "Gehalt", 100_000),
                                     ("16.09.2026", "Trade Republic Bank GmbH", "Sparplan Weltfonds", -20_000)])
        let month = DashboardScope.month("2026-09")
        #expect(store.notCounted(month: "2026-09").count == 1)
        let row = try #require(store.resultMonths?.years[0].rows.first)
        #expect(row.month == "2026-09" && row.result.value == 0 && !row.running)
        #expect(store.resultMonths?.scale.length(row.result.value, in: 128) == 0)
        #expect(store.result(month)?.value == 0 && store.result(month)?.income == 0)
        #expect(store.monthResult(month) == nil, "Graph's result line")
    }

    // MARK: the same totals everywhere

    /// Each month as Numbers shows it (picked, in its row), as Categories and the month's page do, and as Graph heads it.
    /// `lists`: each side's categories add up to it too.
    private func agree(_ store: DashboardStore, lists: Bool = true) throws {
        let dashboard = try #require(store.dashboard), months = try #require(store.resultMonths)
        let rows = months.years.flatMap(\.rows)
        #expect(Set(rows.map(\.month)) == Set(dashboard.barMonthKeys))
        for row in rows {
            let scope = DashboardScope.month(row.month)
            let totals = try #require(store.totals(scope)), result = try #require(store.result(scope))
            #expect(result.income == totals.income && result.expense == totals.expense)
            #expect(row.result == result, "\(row.month): the row")
            store.showCurrent(month: row.month)
            #expect(store.result(.current) == result, "\(row.month): the numbers above")
            if totals.income != 0 || totals.expense != 0 {
                #expect(store.monthResult(scope) == result, "\(row.month): Graph's line")
            } else {
                #expect(store.monthResult(scope) == nil)
            }
            for side in DashboardSide.allCases where lists {
                let listed = store.rows(side: side, scope: scope).reduce(0) { $0 + $1.total }
                #expect(abs(listed - (side == .income ? result.income : result.expense)) < 0.005, "\(row.month) \(side)")
            }
        }
        let all = try #require(store.result(.overview))
        #expect(all.income == dashboard.total.income && all.expense == dashboard.total.expense && !all.soFar)
        #expect(abs(all.value - rows.reduce(0) { $0 + $1.result.value }) < 0.005, "all months make their sum")
        #expect(store.monthResult(.overview) == nil, "Graph shows none on Overview")
    }

    @Test func theSampleAddsUpTheSameInEveryLayout() async throws {
        let bundled = DashboardStore(sample: try Dashboard.sample())
        await bundled.reload()
        try agree(bundled, lists: false)                       // written by hand; its categories are only some of them
        let (phone, _) = try await PhoneSample.backend(empty: false)
        let sample = DashboardStore(phone: phone)
        await sample.reload()
        try agree(sample)
    }

    @Test func withMoneyPaidBackToo() async throws {
        let store = try await store([("01.10.2026", Self.job, "Gehalt", 100_000), ("02.10.2026", "Fiktivlokal", "Abendessen", -9_000),
                                     ("05.10.2026", "Erika Beispiel", "Danke fuer das Essen", 6_000)], chosen: ["salary", "eating-out"])
        let dinner = try #require(store.dashboard?.transactions.first { $0.amount == -90 })
        let back = try #require(store.dashboard?.transactions.first { $0.amount == 60 })
        _ = try await store.phone?.setPayback(from: back.id, to: dinner.id, amount: 60)
        await store.reload()
        #expect(store.result(.overview).map { [$0.income, $0.expense, $0.value] } == [1_000, 30, 970])
        try agree(store)
    }

    // MARK: the bars

    @Test func oneScaleForGainsAndLosses() {
        let both = ResultScale([900, -300, 450, 0, 0.3])
        #expect(both.gain == 900 && both.loss == 300)
        #expect(both.line(in: 120) == 30, "a quarter for the loss, the rest for the gain")
        #expect(both.length(900, in: 120) == 90 && both.length(450, in: 120) == 45)
        #expect(both.length(-300, in: 120) == 30, "euros are as long on both sides")
        #expect(both.length(0, in: 120) == 0 && both.length(0.3, in: 120) == 0 && both.length(-0.49, in: 120) == 0)
        // Small ones stay visible, and never leave their side.
        #expect(both.length(1, in: 120) == ResultScale.least && both.length(-1, in: 120) == ResultScale.least)
        let lopsided = ResultScale([116_000, -5])
        #expect(lopsided.line(in: 120) == ResultScale.least && lopsided.length(-5, in: 120) == ResultScale.least)
        #expect(lopsided.length(116_000, in: 120) == 120 - ResultScale.least)
    }

    @Test func onlyGainsOnlyLossesAndNothing() {
        let gains = ResultScale([100, 400])
        #expect(gains.line(in: 120) == 0 && gains.length(400, in: 120) == 120 && gains.length(100, in: 120) == 30)
        let losses = ResultScale([-100, -400])
        #expect(losses.line(in: 120) == 120 && losses.length(-400, in: 120) == 120 && losses.length(-100, in: 120) == 30)
        for nothing in [ResultScale([]), ResultScale([0, 0.2])] {
            #expect(nothing.line(in: 120) == 0 && nothing.length(0, in: 120) == 0 && nothing.length(50, in: 120) == 0)
        }
    }

    /// The bars get what the names and amounts leave, up to 128 pt, and go when that is too little.
    @Test func theColumnsMakeRoomForTheText() {
        AppFont.register()
        let names = ["December so far", "September"], amounts = ["+€1,749", "−€315"]
        let standard = ResultColumns(width: 354, names: names, amounts: amounts, typeSize: .large)
        #expect(standard.bars == 128 && standard.amounts > 50 && standard.amounts < 62)
        let six = ResultColumns(width: 342, names: names, amounts: ["+€116,697"], typeSize: .large)
        #expect(six.bars.map { $0 > 100 } == true, "six digits on an iPhone 17e")
        let larger = ResultColumns(width: 342, names: names, amounts: amounts, typeSize: .xxxLarge)
        #expect(larger.bars.map { $0 >= ResultColumns.least && $0 < 128 } == true)
        #expect(ResultColumns(width: 200, names: names, amounts: amounts, typeSize: .large).bars == nil)
        #expect(ResultColumns(width: 354, names: ["May"], amounts: ["€0"], typeSize: .accessibility1).bars == nil)
    }

    /// Equal shares, the result's a little more; an amount that needs more than its share takes it from the others.
    @Test func theThreeColumnsShareTheWidth() {
        #expect(ThreeColumns.widths(needs: [80, 80, 90], room: 310) == [100, 100, 110])
        let wide = ThreeColumns.widths(needs: [80, 80, 150], room: 310)
        #expect(wide == [80, 80, 150])
        let uneven = ThreeColumns.widths(needs: [60, 130, 60], room: 310)
        #expect(uneven[1] == 130 && uneven[0] > 60 && uneven[2] > uneven[0] && abs(uneven.reduce(0, +) - 310) < 0.01)
    }

    /// Brief 401: the big number draws its sign, currency and figures each in its own size, from the amount as written.
    @Test func theBigNumbersParts() {
        let cases: [(Double, AppLanguage, AmountParts)] = [
            (897, .english, AmountParts(sign: "+", leading: "€", figures: "897")),
            (897, .german, AmountParts(sign: "+", figures: "897", trailing: "€")),
            (-1_334, .english, AmountParts(sign: "−", leading: "€", figures: "1,334")),
            (-1_334, .german, AmountParts(sign: "−", figures: "1.334", trailing: "€")),
            (115_800, .german, AmountParts(sign: "+", figures: "115.800", trailing: "€")),
            (0, .english, AmountParts(leading: "€", figures: "0")),
            (0, .german, AmountParts(figures: "0", trailing: "€")),
        ]
        for (value, language, parts) in cases {
            #expect(AmountParts(Money.signedTotal(value, language: language)) == parts, "\(value) in \(language)")
        }
        #expect(AmountParts("—") == AmountParts(figures: "—"), "text without figures stays whole")
    }

    // MARK: the words

    @Test func theMonthAndWhatItsNumberIs() async throws {
        let store = try await store([("01.09.2026", Self.job, "Gehalt", 51_300), ("11.10.2026", Self.shop, "REWE", -31_500)])
        let months = try #require(store.dashboard?.months), september = months[0], october = months[1]
        #expect(ResultWording.month(september, language: .english) == "September 2026")
        #expect(ResultWording.month(september, language: .german) == "September 2026")
        #expect(ResultWording.month(october, language: .english) == "October so far")
        #expect(ResultWording.month(october, language: .german) == "Oktober bisher")
        #expect(ResultWording.caption(running: false, lastPayment: "2026-10-11", language: .english) == "Result")
        #expect(ResultWording.caption(running: false, lastPayment: nil, language: .german) == "Summe")
        #expect(ResultWording.caption(running: true, lastPayment: "2026-10-11", language: .english) == "Result until 11 October")
        #expect(ResultWording.caption(running: true, lastPayment: "2026-10-11", language: .german) == "Summe bis 11. Oktober")
        #expect(ResultWording.caption(running: true, lastPayment: nil, language: .german) == "Summe bisher")
        // VoiceOver.
        let gain = try #require(store.result(.month("2026-09"))), loss = try #require(store.result(.month("2026-10")))
        #expect(ResultWording.spoken(september, result: gain, language: .english) == "September, result plus €513")
        #expect(ResultWording.spoken(september, result: gain, language: .german) == "September, Summe plus 513\u{a0}€")
        #expect(ResultWording.spoken(october, result: loss, language: .english) == "October so far, result minus €315")
        #expect(ResultWording.spoken(october, result: loss, language: .german) == "Oktober bisher, Summe minus 315\u{a0}€")
        #expect(ResultWording.spoken(0.2, language: .english) == "€0")
    }
}
