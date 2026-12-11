import Foundation

// The months of the layout Numbers (brief 390): every month the dashboard has with its result, the bars' one scale, and the
// words around them. Pure, so tests pin it; the look is `Screens/NumbersScreen.swift`.

/// Every month with its result, newest first, by year.
nonisolated struct ResultMonths: Equatable {
    struct Row: Identifiable, Equatable {
        /// `YYYY-MM`
        let month: String
        let result: MonthResult
        /// The month still runs: it stands quietly, without a bar, as its result isn't final.
        let running: Bool
        var leftOut = false
        var canSelect: Bool { !leftOut || result.income != 0 || result.expense != 0 }
        var id: String { month }
    }

    struct Year: Identifiable, Equatable {
        let year: Int
        /// The year stands above its months; the newest one needs no heading.
        let hasHeading: Bool
        let rows: [Row]
        var id: Int { year }
    }

    let years: [Year]
    let scale: ResultScale
    /// The day of the running month's newest bank payment (`YYYY-MM-DD`); nil without one.
    let lastPayment: String?
    var isEmpty: Bool { years.isEmpty }

    init(_ dashboard: Dashboard) {
        let eligible = Set(dashboard.barMonthKeys)
        let rows = dashboard.months.reversed().filter { $0.isLeftOut || eligible.contains($0.key) }.map { month in
            Row(month: month.key,
                result: MonthResult(orZero: dashboard.byMonth[month.key]?.totals
                                        ?? Totals(expense: 0, income: 0, categories: [], incomeBuckets: []),
                                    soFar: month.partial),
                running: month.partial, leftOut: month.isLeftOut)
        }
        let byYear = Dictionary(grouping: rows) { Int($0.month.prefix(4)) ?? 0 }
        let newest = byYear.keys.max()
        years = byYear.keys.sorted(by: >).map { Year(year: $0, hasHeading: $0 != newest, rows: byYear[$0] ?? []) }
        scale = ResultScale(rows.filter { !$0.running && !$0.leftOut }.map(\.result.value))
        let running = dashboard.barMonths.last { $0.partial }?.key
        lastPayment = running.flatMap { key in
            dashboard.transactions.lazy
                .filter { $0.month == key && $0.receiptId == nil && $0.coveredBy == nil }
                .map { String($0.date.prefix(10)) }.max()
        }
    }
}

/// One scale for all months' bars: gains go right from a line, losses left, and the line stands where the largest gain and
/// the largest loss both fit. The running month is not part of it.
nonisolated struct ResultScale: Equatable {
    /// The largest gain and the largest loss, in euros (0: none).
    let gain: Double
    let loss: Double
    /// No bar is shorter, so a small result is still seen on its side.
    static let least: CGFloat = 3

    init(_ results: [Double]) {
        let shown = results.filter(Self.isShown)
        gain = max(0, shown.max() ?? 0)
        loss = max(0, -(shown.min() ?? 0))
    }

    /// A result that reads as €0 has no bar.
    static func isShown(_ result: Double) -> Bool { abs(result) >= 0.5 }

    /// How far the line stands from the left edge of bars `width` wide.
    func line(in width: CGFloat) -> CGFloat {
        guard loss > 0 else { return 0 }
        guard gain > 0 else { return width }
        return min(max(width * loss / (gain + loss), Self.least), width - Self.least)
    }

    /// A bar's length, from the line to its side.
    func length(_ result: Double, in width: CGFloat) -> CGFloat {
        guard Self.isShown(result) else { return 0 }
        let line = line(in: width)
        let room = result > 0 ? width - line : line, largest = result > 0 ? gain : loss
        guard largest > 0 else { return 0 }
        return min(max(CGFloat(abs(result) / largest) * room, Self.least), room)
    }
}

nonisolated enum ResultWording {
    /// The line above the big number: "November 2026", while it runs "December so far".
    static func month(_ month: Month, language: AppLanguage = .current) -> String {
        guard !month.isLeftOut, !month.partial, let date = WidgetFormatting.monthDate(month.key) else {
            return CurrentMonthWording.other(month, language: language)
        }
        return written(date, language) { $0.month(.wide).year() }
    }

    /// Under the big number: "Result", while the month runs "Result until 11 December" (the day of its newest bank payment),
    /// and "Result so far" without one.
    static func caption(running: Bool, lastPayment: String?, language: AppLanguage = .current) -> String {
        guard running else { return language.string("Result") }
        guard let lastPayment, let date = WidgetFormatting.date(lastPayment) else { return language.string("Result so far") }
        let day = written(date, language) { $0.day().month(.wide) }
        return language.string("Result until \(day)")
    }

    /// VoiceOver says the sign as a word: "plus €513", "minus €315", "€0".
    static func spoken(_ value: Double, language: AppLanguage = .current) -> String {
        let amount = Money.total(abs(value), language: language)
        guard ResultScale.isShown(value) else { return amount }
        return value > 0 ? language.string("plus \(amount)") : language.string("minus \(amount)")
    }

    /// VoiceOver, a month's row: "October, result plus €513", "December so far, result plus €1,608".
    static func spoken(_ month: Month, result: MonthResult, language: AppLanguage = .current) -> String {
        let name = CurrentMonthWording.other(month, language: language)
        let amount = spoken(result.value, language: language)
        return language.string("\(name), result \(amount)")
    }

    private static func written(_ date: Date, _ language: AppLanguage,
                                _ style: (Date.FormatStyle) -> Date.FormatStyle) -> String {
        let calendar = WidgetFormatting.calendar
        return date.formatted(style(Date.FormatStyle(date: .omitted, time: .omitted, locale: language.locale,
                                                     calendar: calendar, timeZone: calendar.timeZone)))
    }
}

extension DashboardStore {
    /// The start screen's months, built once per dashboard.
    var resultMonths: ResultMonths? {
        guard let dashboard else { return nil }
        if let builtResultMonths, builtResultMonths.revision == revision { return builtResultMonths.months }
        let months = ResultMonths(dashboard)
        builtResultMonths = (revision, months)
        return months
    }
}
