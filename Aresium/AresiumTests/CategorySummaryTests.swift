import Foundation
import Testing
@testable import Aresium

/// The top of a category's page (the calmer look, 2026-12-12): the month Current shows with the category's total, and its
/// average month over the months the side's average counts.
struct CategorySummaryTests {
    private func month(_ number: Int, partial: Bool = false, leftOut: Bool = false) -> Month {
        Month(key: "2026-\(String(format: "%02d", number))", label: "", short: "", year: 2026, month: number, days: 30,
              partial: partial, coverage: leftOut ? .leftOut : nil)
    }

    @Test func aCategorysAverageCountsTheSidesMonthsWithEmptyMonthsAsNothing() throws {
        // The engine counted July to September for the side (June began late, October still runs).
        let side = MonthlyAverage(cents: 150_000, count: 3, first: "2026-07", last: "2026-09")
        let months = (6...10).map { month($0, partial: $0 == 10) }
        let totals = ["2026-06": 500.0, "2026-07": 30.10, "2026-09": 60.205, "2026-10": 999.0]
        let average = try #require(side.over(months) { totals[$0] ?? 0 })
        // (3010 + 0 + 6021) / 3 = 3010.33 cents: €30.10, August's nothing counted as €0.
        #expect(average.cents == 3010 && average.count == 3 && average.first == "2026-07" && average.last == "2026-09")
        // The months the engine counted are no longer all there (the dashboard changed meanwhile): no average.
        #expect(side.over(months.filter { $0.key != "2026-08" }) { totals[$0] ?? 0 } == nil)
        #expect(side.over((6...10).map { month($0, leftOut: $0 == 8) }) { totals[$0] ?? 0 } == nil)
    }

    @Test func theTopSaysTheMonthItsTotalAndTheAverage() {
        let average = MonthlyAverage(cents: 37_140, count: 7, first: "2026-04", last: "2026-10")
        let finished = CategorySummary(month: month(11), total: 421.6, side: .expenses, average: average, language: .english)
        #expect(finished.month == "November 2026")
        #expect(finished.total == "€422")
        #expect(finished.average == "€371")
        #expect(finished.spoken == "November 2026, €422 spent, Average of the finished months: €371 a month")

        let running = CategorySummary(month: month(12, partial: true), total: 0, side: .income, average: nil,
                                      language: .english)
        #expect(running.month == "December so far")
        #expect(running.total == "€0")
        #expect(running.average == nil)
        #expect(running.spoken == "December so far, €0 received")

        let german = CategorySummary(month: month(11), total: 421.6, side: .expenses, average: average, language: .german)
        #expect(german.month == "November 2026")
        #expect(german.total == "422\u{a0}€")
        #expect(german.average == "371\u{a0}€")
        #expect(CategorySummary.averageTitle(language: .german) == "Durchschnitt")
    }
}
