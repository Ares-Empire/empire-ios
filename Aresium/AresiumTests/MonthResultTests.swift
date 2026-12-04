import Foundation
import Testing
@testable import Aresium

/// Brief 387, part 3: a month's result under its total. Made-up payments.
@MainActor
@Suite(.serialized)
struct MonthResultTests {
    private func totals(_ income: Double, _ expense: Double) -> Totals {
        Totals(expense: expense, income: income, categories: [], incomeBuckets: [])
    }

    @Test func itSaysTheOtherSideAndTheResult() throws {
        let result = try #require(MonthResult(totals(2_664, 1_767), soFar: false))
        #expect(result.oneLine(from: .expenses, language: .english) == "€2,664 received · Result +€897")
        #expect(result.oneLine(from: .income, language: .english) == "€1,767 spent · Result +€897")
        #expect(result.oneLine(from: .expenses, language: .german) == "2.664\u{a0}€ erhalten · Ergebnis +897\u{a0}€")
        #expect(result.oneLine(from: .income, language: .german) == "1.767\u{a0}€ ausgegeben · Ergebnis +897\u{a0}€")
    }

    @Test func aLossARunningMonthAndNothingLeft() throws {
        let loss = try #require(MonthResult(totals(1_200, 1_515), soFar: true))
        #expect(loss.result(language: .english) == "Result so far −€315")
        #expect(loss.result(language: .german) == "Ergebnis bisher −315\u{a0}€")
        let even = try #require(MonthResult(totals(80, 80), soFar: false))
        #expect(even.result(language: .english) == "Result €0")
        #expect(even.result(language: .german) == "Ergebnis 0\u{a0}€")
        #expect(MonthResult(totals(80.3, 80), soFar: false)?.result(language: .english) == "Result €0")
        #expect(MonthResult(totals(0, 12.5), soFar: false)?.oneLine(from: .expenses, language: .english)
                == "€0 received · Result −€13")
        #expect(MonthResult(totals(0, 0), soFar: true) == nil, "an empty month says nothing")
        #expect(MonthResult(totals(0.3, 0.1), soFar: false)?.value == 0.2)
    }

    /// Only a month has one: Current's month, a month's page, never Overview. Today is 2026-10-30 in the test's engine.
    @Test func onlyMonthsHaveOne() async throws {
        let phone = try await PhoneCountingTests.backend(chosen: ["groceries", "salary"])
        _ = try await phone.importFiles([PhoneTest.vrBank([("01.09.2026", "Fiktiv Werke GmbH", "Gehalt", 120_000),
                                                           ("02.09.2026", "REWE Markt GmbH", "REWE", -150_000),
                                                           ("02.10.2026", "REWE Markt GmbH", "REWE", -4_000)])])
        let store = DashboardStore(phone: phone)
        #expect(store.monthResult(.current) == nil, "nothing loaded yet")
        await store.reload()
        #expect(store.monthResult(.overview) == nil)
        #expect(store.monthResult(.month("2026-09"))?.result(language: .english) == "Result −€300")
        #expect(store.monthResult(.month("2026-10"))?.result(language: .english) == "Result so far −€40")
        #expect(store.monthResult(month: "2020-01") == nil)
        for scope in [DashboardScope.current, .month("2026-09")] {
            let result = try #require(store.monthResult(scope)), totals = try #require(store.totals(scope))
            #expect(result.income == totals.income && result.expense == totals.expense)
        }
    }

    /// Money paid back for an expense is in neither total, so the result stays the same and each side's line agrees with the other side's headline.
    @Test func moneyPaidBackStaysOut() async throws {
        let phone = try await PhoneCountingTests.backend(chosen: ["groceries", "salary", "eating-out"])
        _ = try await phone.importFiles([PhoneTest.vrBank([("01.10.2026", "Fiktiv Werke GmbH", "Gehalt", 100_000),
                                                           ("02.10.2026", "Fiktivlokal", "Abendessen", -9_000),
                                                           ("05.10.2026", "Erika Beispiel", "Danke fuer das Essen", 6_000)])])
        let store = DashboardStore(phone: phone)
        await store.reload()
        let dinner = try #require(store.dashboard?.transactions.first { $0.amount == -90 })
        let back = try #require(store.dashboard?.transactions.first { $0.amount == 60 })
        let before = try #require(store.monthResult(.month("2026-10")))
        #expect(before.income == 1_060 && before.expense == 90 && before.value == 970)
        _ = try await phone.setPayback(from: back.id, to: dinner.id, amount: 60)
        await store.reload()
        let after = try #require(store.monthResult(.month("2026-10")))
        #expect(after.income == 1_000 && after.expense == 30 && after.value == 970)
        #expect(after.oneLine(from: .expenses, language: .english) == "€1,000 received · Result so far +€970")
    }
}
