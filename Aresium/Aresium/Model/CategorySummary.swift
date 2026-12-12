import Foundation

/// The top of a category's page (the owner, 2026-12-12: "just making the graph coloured might not be that common"): the
/// month Current shows with the category's total in it, beside the category's average month, as a finance app heads a
/// category. Words and amounts are made here; `CategorySummaryView` only lays them out.
nonisolated struct CategorySummary: Equatable {
    /// "November 2026", while it runs "December so far" (`ResultWording.month`).
    let month: String
    /// The category's total in that month in whole euros, as the start screen writes it: "€422", "€0" without payments.
    let total: String
    /// "€371"; nil below two finished months (`MonthlyAverage`).
    let average: String?
    /// VoiceOver reads the top as one: "November 2026, €422 spent, Average of the finished months: €371 a month".
    let spoken: String

    init(month: Month, total: Double, side: DashboardSide, average: MonthlyAverage?, language: AppLanguage = .current) {
        self.month = ResultWording.month(month, language: language)
        self.total = Money.total(total, language: language)
        self.average = average.map { Money.total($0.amount, language: language) }
        let caption = side == .expenses ? language.string("spent") : language.string("received")
        spoken = ([self.month, "\(self.total) \(caption)"]
                  + (average.map { [FixedCostWords.averageSpoken($0.cents, language: language)] } ?? []))
            .joined(separator: ", ")
    }

    /// The caps line over the average.
    static func averageTitle(language: AppLanguage = .current) -> String { language.string("Average") }
}

extension MonthlyAverage {
    /// The same months' average of another total, such as one category's: the months this average counts, which the engine
    /// chose (finished months, without a first month that began after its 7th, `monthlyAverage(side:)`), a month without
    /// any as €0, rounded to whole cents as the engine rounds. nil when `months` no longer holds all of them (the
    /// dashboard changed since the engine counted).
    func over(_ months: [Month], total: (String) -> Double) -> MonthlyAverage? {
        let counted = months.filter { $0.key >= first && $0.key <= last && !$0.partial && !$0.isLeftOut }
        guard count > 0, counted.count == count else { return nil }
        let cents = counted.reduce(0) { $0 + Int((total($1.key) * 100).rounded()) }
        return MonthlyAverage(cents: Int((Double(cents) / Double(count)).rounded()), count: count, first: first, last: last)
    }
}

extension DashboardStore {
    /// A category's average month on a side, over the months that side's average counts (nil until it is built, and below
    /// two finished months).
    func categoryAverage(_ name: String, side: DashboardSide) -> MonthlyAverage? {
        guard let dashboard, let base = monthlyAverage(side: side) else { return nil }
        let totals = Dictionary(months(category: name, side: side).map { ($0.month.key, $0.total) }) { first, _ in first }
        return base.over(dashboard.barMonths) { totals[$0] ?? 0 }
    }

    /// The top of a category's page: the month Current shows (`currentMonth`) and the category's average month.
    func categorySummary(_ name: String, side: DashboardSide) -> CategorySummary? {
        guard let month = month(.current) else { return nil }
        let total = months(category: name, side: side).first { $0.month.key == month.key }?.total ?? 0
        return CategorySummary(month: month, total: total, side: side, average: categoryAverage(name, side: side))
    }
}
