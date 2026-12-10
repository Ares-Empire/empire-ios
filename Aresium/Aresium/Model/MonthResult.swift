import Foundation

/// A month's income minus its expenses (brief 387), from the same totals its two pages head their numbers with, so money
/// paid back counts here as it does there. A piece of its own: it takes a month's totals, whatever page shows it.
nonisolated struct MonthResult: Equatable {
    let income: Double
    let expense: Double
    /// The running month: its result can still change.
    let soFar: Bool

    /// nil in a month with neither income nor expenses: "€0 received · Result €0" would only be noise under a total.
    init?(_ totals: Totals, soFar: Bool) {
        guard totals.income != 0 || totals.expense != 0 else { return nil }
        self.init(orZero: totals, soFar: soFar)
    }

    /// Where the result is a number of its own (brief 390: the layouts Numbers and Categories): €0 in such a month too.
    init(orZero totals: Totals, soFar: Bool) {
        income = totals.income
        expense = totals.expense
        self.soFar = soFar
    }

    /// In whole cents, so no binary rest of the two sums turns half a euro the wrong way.
    var value: Double { ((income - expense) * 100).rounded() / 100 }

    /// The other side's total, with that side's word: "€2,664 received" on Expenses, "€1,767 spent" on Income.
    func otherSide(from side: DashboardSide, language: AppLanguage = .current) -> String {
        side == .expenses ? language.string("\(Money.total(income, language: language)) received")
                          : language.string("\(Money.total(expense, language: language)) spent")
    }

    /// "Result +€897", in a loss "Result −€230", while the month runs "Result so far +€897".
    func result(language: AppLanguage = .current) -> String {
        let amount = Money.signedTotal(value, language: language)
        return soFar ? language.string("Result so far \(amount)") : language.string("Result \(amount)")
    }

    func oneLine(from side: DashboardSide, language: AppLanguage = .current) -> String {
        otherSide(from: side, language: language) + " · " + result(language: language)
    }
}

extension DashboardStore {
    /// The result of a scope as a number of its own (brief 390): its month's, €0 in one without income and expenses, or
    /// what all months make (Overview). nil while nothing is loaded.
    func result(_ scope: DashboardScope) -> MonthResult? {
        totals(scope).map { MonthResult(orZero: $0, soFar: scope.isMonth && month(scope)?.partial == true) }
    }

    /// The month a scope counts; nil for Overview.
    func month(_ scope: DashboardScope) -> Month? {
        guard let key = monthKey(scope) else { return nil }
        return dashboard?.months.first { $0.key == key }
    }

    /// The result under a page's total; nil on Overview, which is no month.
    func monthResult(_ scope: DashboardScope) -> MonthResult? {
        guard scope.isMonth, let key = monthKey(scope) else { return nil }
        return monthResult(month: key)
    }

    func monthResult(month key: String) -> MonthResult? {
        guard let dashboard, let month = dashboard.months.first(where: { $0.key == key }),
              !month.isLeftOut || dashboard.hasLeftOutResult(month),
              let totals = dashboard.byMonth[key]?.totals else { return nil }
        return MonthResult(totals, soFar: month.partial)
    }
}
