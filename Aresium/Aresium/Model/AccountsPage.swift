import Foundation

/// The Accounts page (brief 426d), read from the engine's `AccountsProjection` alone: the header's total or change, the
/// graph, a month's card, the accounts at that month's end and Numbers' Accounts row. Pure, so tests pin it;
/// `AccountsMonthScreen` draws it.
///
/// Every amount is an engine field written out. The one sum is "Counted differently": its four attributed parts in one
/// line, and cash as receipt-and-cash entries plus covered cash, which cancel within a month (owner, 2026-12-11). An
/// unknown balance or total stays unknown: it has no amount here, never €0 (council item 9). The month's card and the
/// account rows show cents, so their lines add up to what they show; the header, the graph and Numbers' row whole euros.
nonisolated struct AccountsPage {
    /// What the graph draws: the accounts' total while today's is known, else their change since the first month
    /// (council item 9: the total only where every listed account is known).
    enum ChartMode: Equatable { case total, change }

    /// A line of the month's card: its words, its signed amount and a smaller line beneath.
    struct Line: Equatable {
        let title: String
        let amount: String
        var detail: String? = nil
        /// VoiceOver: the words, the amount with its sign as a word, the line beneath.
        let spoken: String
    }

    struct Card: Equatable {
        /// The month in capitals: "November", the running one "December so far".
        let heading: String
        /// Result, Savings & investing, Own transfers and Counted differently (the last two only when not zero).
        let lines: [Line]
        /// Below the divider: the booked change, "From €X to €Y" beneath when both ends are known and differ by exactly it.
        let onAccounts: Line
    }

    /// Where an account's balance comes from, as the row's grey line says it.
    enum Source: Equatable {
        /// A bank's file: "From the file, 30 October" (the day when the engine gives one).
        case file(day: String?)
        /// Counted on from a balance the person typed (the pen).
        case typed
        /// No balance: the contract carries no reason, so the row says only "Balance unknown".
        case unknown
        /// A balance whose source the app doesn't know (read leniently): no line.
        case unnamed
    }

    struct Row: Equatable, Identifiable {
        let id: String
        let name: String
        /// The balance at the month's end; nil: unknown (the row offers "Type balance").
        let balance: String?
        let source: Source
        /// The source's words; nil for `.unnamed`.
        let sourceLine: String?
        /// The pen, which opens the typed-balance sheet: the account has a typed balance, also when the figure shown
        /// comes from a bank's file (a typed balance the file disagrees with breaks the graph and must stay reachable,
        /// review of 426d #1).
        let editsTypedBalance: Bool
        /// The month's change, signed, under the balance or the button: there for unknown accounts too.
        let change: String
        /// VoiceOver: "plus €524.00 in November".
        let spokenChange: String
    }

    struct Accounts: Equatable {
        /// "Accounts on 31 October", "Accounts on 30 November, 1 of 3 known".
        let heading: String
        let rows: [Row]
    }

    /// The header beside "Accounts": today's total and its day, or the change since the first month.
    struct Header: Equatable {
        /// nil: none to show (never €0 for an unknown total).
        let amount: String?
        let caption: String?
    }

    let accounts: AccountsProjection
    /// The months, oldest first (`YYYY-MM`).
    let keys: [String]
    private let names: [String: String]
    /// The accounts that have a typed balance (`Dashboard.typedBalanceAccounts`).
    private let typedBalances: Set<String>
    private let dashboardMonths: [String: Month]
    /// The two categories' names as the person's categories show them (the engine's catalog).
    private let savings: String
    private let ownTransfers: String
    private let language: AppLanguage

    /// nil: the accounts are unavailable (no projection, an engine failure such as `reconciliationMismatch`, or no month);
    /// the page then shows that state and never a part of the card.
    init?(_ accounts: AccountsProjection?, names: [String: String], typedBalances: Set<String> = [], months: [Month],
          savings: String, ownTransfers: String, language: AppLanguage = .current) {
        guard let accounts, accounts.error == nil, !accounts.months.isEmpty else { return nil }
        self.accounts = accounts
        keys = accounts.months.keys.sorted()
        self.names = names
        self.typedBalances = typedBalances
        dashboardMonths = Dictionary(months.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        self.savings = savings
        self.ownTransfers = ownTransfers
        self.language = language
    }

    /// Today's month, which is still running (its point is dashed, its card "so far").
    var runningKey: String { String(accounts.latest.asOf.prefix(7)) }

    /// The month a page opens on: the one asked for while the accounts have it, else the newest.
    func opening(_ key: String) -> String { accounts.months[key] != nil ? key : keys.last ?? key }

    /// The month before or after `key` (VoiceOver's adjustable action); nil at either end.
    func month(after key: String, by step: Int) -> String? {
        guard let index = keys.firstIndex(of: key), keys.indices.contains(index + step) else { return nil }
        return keys[index + step]
    }

    // MARK: - header, range, graph

    var chartMode: ChartMode { accounts.latest.totalCents == nil ? .change : .total }

    /// "€9,105 on 2 December" while today's total is known; else "+€4,925 since April", the change of the counted
    /// bookings from the first month to today.
    var header: Header {
        let latest = accounts.latest
        if let total = latest.totalCents {
            return Header(amount: Self.balance(total, language: language),
                          caption: language.string("on \(Self.day(latest.asOf, language: language))"))
        }
        guard let today = accounts.months[runningKey], today.asOf == latest.asOf, let first = keys.first else {
            return Header(amount: nil, caption: nil)
        }
        return Header(amount: Self.signed(today.changeSinceStartCents, language: language),
                      caption: language.string("since \(monthName(first))"))
    }

    /// The months the page spans: "Apr 2026 – Dec 2026".
    var range: String {
        guard let first = keys.first, let last = keys.last else { return "" }
        return first == last ? title(first) : "\(title(first)) – \(title(last))"
    }

    /// The graph's points, one per month at its end: the total (or the change since the first month, `chartMode`), from
    /// the engine's `absolutePoints` and `changePoints`. A month left out of the numbers or without a known total has no
    /// point, and the line parts there (each `segment` is its own line); so does an unknown total the engine reports
    /// between two month ends (a break's first or last day).
    var chart: [ChartPoint] {
        var points: [ChartPoint] = []
        var segment = 0
        var previousEnd: String?
        for (index, key) in keys.enumerated() {
            guard let month = accounts.months[key] else { continue }
            if chartMode == .total, let previousEnd, accounts.absolutePoints.contains(where: {
                $0.asOf > previousEnd && $0.asOf < month.asOf && $0.totalCents == nil
            }) {
                segment += 1
            }
            previousEnd = month.asOf
            guard let cents = pointCents(key) else {
                segment += 1
                continue
            }
            points.append(ChartPoint(index: index, label: shortTitle(key), value: Double(cents) / 100, title: title(key),
                                     running: key == runningKey, segment: segment))
        }
        return points
    }

    /// A month's point on the graph: the engine's total or change at the month's end; nil for a month left out of the
    /// numbers, an unknown total, or no point at that day.
    private func pointCents(_ key: String) -> Int? {
        guard let month = accounts.months[key], dashboardMonths[key]?.isLeftOut != true else { return nil }
        switch chartMode {
        case .total: return accounts.absolutePoints.first { $0.asOf == month.asOf }?.totalCents
        case .change: return accounts.changePoints.first { $0.asOf == month.asOf }?.changeSinceStartCents
        }
    }

    /// Every month under the graph, a point or not, so a gap keeps its name and can still be picked.
    var axis: [ChartPoint] {
        keys.enumerated().map { index, key in ChartPoint(index: index, label: shortTitle(key), value: 0, title: title(key)) }
    }

    func index(of key: String) -> Int? { keys.firstIndex(of: key) }

    /// VoiceOver's value of the graph: the picked month and its point ("November 2026, €7,497"; a change with its sign
    /// as a word), the month alone where the line has no point.
    func spoken(_ key: String) -> String {
        let name = Self.format(key, language: language) { $0.month(.wide).year() } ?? key
        guard let cents = pointCents(key) else { return name }
        let amount = chartMode == .change ? ResultWording.spoken(Double(cents) / 100, language: language)
            : Self.balance(cents, language: language)
        return [name, amount].joined(separator: ", ")
    }

    func key(at index: Int) -> String? { keys.indices.contains(index) ? keys[index] : nil }

    // MARK: - the month's card

    func card(_ key: String) -> Card? {
        guard let month = accounts.months[key] else { return nil }
        var lines = [line(language.string("Result"), month.resultCents)]
        var savingsLine = line(savings, month.savingsAndInvestingCents)
        if month.savingsAndInvestingOutCents != 0 && month.savingsAndInvestingInCents != 0 {
            let paidIn = Self.preciseAmount(month.savingsAndInvestingOutCents, language: language)
            let paidOut = Self.preciseAmount(month.savingsAndInvestingInCents, language: language)
            savingsLine = line(savings, month.savingsAndInvestingCents,
                               detail: language.string("\(paidIn) paid in, \(paidOut) paid out"))
        }
        lines.append(savingsLine)
        if month.ownTransfersCents != 0 {
            let out = Self.preciseAmount(month.ownTransfersOutCents, language: language)
            let incoming = Self.preciseAmount(month.ownTransfersInCents, language: language)
            lines.append(line(ownTransfers, month.ownTransfersCents,
                              detail: language.string("\(out) out, \(incoming) in")))
        }
        let cash = month.receiptAndCashEntriesCents + month.coveredCashCents
        let differently = month.paybackAdjustmentCents + cash + month.paypalFoldingTimingCents
        if differently != 0 {
            var parts: [String] = []
            if month.paybackAdjustmentCents != 0 {
                parts.append(language.string("\(Self.preciseSigned(month.paybackAdjustmentCents, language: language)) paid back"))
            }
            if cash != 0 { parts.append(language.string("\(Self.preciseSigned(cash, language: language)) cash")) }
            if month.paypalFoldingTimingCents != 0 {
                let timing = Self.preciseSigned(month.paypalFoldingTimingCents, language: language)
                parts.append(language.string("\(timing) PayPal, another month"))
            }
            lines.append(line(language.string("Counted differently"), differently, detail: parts.joined(separator: ", ")))
        }
        // "From … to …" only when both ends are known and lie exactly the booked change apart. The ends come from balance
        // anchors (a file's closing, a typed balance), the booked change from the bookings: anchors that disagree (a break
        // between them, statements that don't add up) would put ends beneath the line that contradict it. The running
        // month is held to the same rule.
        var fromTo: String?
        if let opening = month.openingCents, let closing = month.totalCents, closing - opening == month.bookedChangeCents {
            let from = Self.preciseBalance(opening, language: language)
            let to = Self.preciseBalance(closing, language: language)
            fromTo = language.string("From \(from) to \(to)")
        }
        return Card(heading: cardHeading(key), lines: lines,
                    onAccounts: line(language.string("On the accounts"), month.bookedChangeCents, detail: fromTo))
    }

    private func line(_ title: String, _ cents: Int, detail: String? = nil) -> Line {
        let spoken = [title, Self.spokenPrecise(cents, language: language), detail].compactMap { $0 }
        return Line(title: title, amount: Self.preciseSigned(cents, language: language), detail: detail,
                    spoken: spoken.joined(separator: ", "))
    }

    private func cardHeading(_ key: String) -> String {
        let name = monthName(key)
        if dashboardMonths[key]?.isLeftOut == true { return language.string("\(name) · Left out") }
        return key == runningKey ? language.string("\(name) so far") : name
    }

    // MARK: - the accounts at the month's end

    func accountsAt(_ key: String) -> Accounts? {
        guard let month = accounts.months[key] else { return nil }
        let day = Self.day(month.asOf, language: language)
        let heading = month.knownCount < month.accountCount
            ? language.string("Accounts on \(day), \(month.knownCount) of \(month.accountCount) known")
            : language.string("Accounts on \(day)")
        let monthName = monthName(key)
        let rows = month.rows.map { row in
            let source: Source
            if row.balanceCents == nil {
                source = .unknown
            } else {
                switch row.source {
                case "bank": source = .file(day: row.sourceDay.flatMap { LedgerExport.isDay($0) ? $0 : nil })
                case "typed": source = .typed
                default: source = .unnamed
                }
            }
            let change = Self.spokenPrecise(row.changeCents, language: language)
            return Row(id: row.accountId, name: names[row.accountId] ?? language.string("Account"),
                       balance: row.balanceCents.map { Self.preciseBalance($0, language: language) }, source: source,
                       sourceLine: sourceLine(source),
                       editsTypedBalance: source == .typed || typedBalances.contains(row.accountId),
                       change: Self.preciseSigned(row.changeCents, language: language),
                       spokenChange: language.string("\(change) in \(monthName)"))
        }
        return Accounts(heading: heading, rows: rows)
    }

    private func sourceLine(_ source: Source) -> String? {
        switch source {
        case let .file(day?): language.string("From the file, \(Self.day(day, language: language))")
        case .file(nil): language.string("From the file")
        case .typed: language.string("Counted on from what you typed")
        case .unknown: language.string("Balance unknown")
        case .unnamed: nil
        }
    }

    /// The footer on investments: only while some month moved money into or out of Savings & investing. The engine gives
    /// no figure since the start (TODO(api) in brief 426d's report), so it names where the months' figures are.
    var showsInvestments: Bool {
        accounts.months.values.contains { $0.savingsAndInvestingOutCents != 0 || $0.savingsAndInvestingInCents != 0 }
    }

    var investmentsNote: String {
        language.string("What you paid in and out shows under \(savings) each month. Bank files don't say what it is worth today.")
    }

    // MARK: - Numbers' Accounts row

    /// Numbers' row under the two cards: today's total and its day ("€9,105", "on 2 Dec"), or "—" with how many are
    /// known; beneath "Accounts" the picked month's booked change ("+€647 in November").
    struct NumbersRow: Equatable {
        let total: String
        let caption: String?
        let change: String?
        let spoken: String
    }

    func numbersRow(_ key: String) -> NumbersRow {
        let latest = accounts.latest
        let total: String, caption: String?, spokenTotal: String
        if let cents = latest.totalCents {
            total = Self.balance(cents, language: language)
            caption = language.string("on \(Self.shortDay(latest.asOf, language: language))")
            spokenTotal = [total, Self.day(latest.asOf, language: language)].joined(separator: ", ")
        } else {
            total = "—"
            caption = latest.accountCount > 0 ? language.string("\(latest.knownCount) of \(latest.accountCount) known") : nil
            spokenTotal = [language.string("Balance unknown"), caption].compactMap { $0 }.joined(separator: ", ")
        }
        var change: String?, spokenChange: String?
        if let month = accounts.months[key] {
            let name = monthName(key)
            change = language.string("\(Self.signed(month.bookedChangeCents, language: language)) in \(name)")
            spokenChange = language.string("\(ResultWording.spoken(Double(month.bookedChangeCents) / 100, language: language)) in \(name)")
        }
        let spoken = [language.string("Accounts"), spokenTotal, spokenChange].compactMap { $0 }.joined(separator: ", ")
        return NumbersRow(total: total, caption: caption, change: change, spoken: spoken)
    }

    // MARK: - words

    private func title(_ key: String) -> String {
        if let month = dashboardMonths[key] { return month.title(language) }
        return Self.format(key, language: language) { $0.month(.abbreviated).year() } ?? key
    }

    private func shortTitle(_ key: String) -> String {
        if let month = dashboardMonths[key] { return month.shortTitle(language) }
        return Self.format(key, language: language) { $0.month(.abbreviated) } ?? key
    }

    /// "November"; with its year where it isn't today's.
    private func monthName(_ key: String) -> String {
        guard key.prefix(4) != runningKey.prefix(4) else { return CurrentMonthWording.monthName(key, language: language) }
        return Self.format(key, language: language) { $0.month(.wide).year() } ?? key
    }

    private static func format(_ key: String, language: AppLanguage,
                               _ style: (Date.FormatStyle) -> Date.FormatStyle) -> String? {
        guard let date = WidgetFormatting.monthDate(key) else { return nil }
        return written(date, language: language, style)
    }

    private static func written(_ date: Date, language: AppLanguage,
                                _ style: (Date.FormatStyle) -> Date.FormatStyle) -> String {
        let calendar = WidgetFormatting.calendar
        return date.formatted(style(Date.FormatStyle(date: .omitted, time: .omitted, locale: language.locale,
                                                     calendar: calendar, timeZone: calendar.timeZone)))
    }

    /// A day as the page names it: "2 December" / "2. Dezember"; the text as given when it is no day.
    static func day(_ value: String, language: AppLanguage = .current) -> String {
        guard let date = WidgetFormatting.date(value) else { return value }
        return written(date, language: language) { $0.day().month(.wide) }
    }

    /// The same, shorter for Numbers' row: "2 Dec" / "2. Dez.".
    static func shortDay(_ value: String, language: AppLanguage = .current) -> String {
        guard let date = WidgetFormatting.date(value) else { return value }
        return written(date, language: language) { $0.day().month(.abbreviated) }
    }

    // MARK: - amounts

    /// A balance in whole euros, a negative one with its minus before the currency: "€5,452", "−€120" / "−120 €".
    static func balance(_ cents: Int, language: AppLanguage = .current) -> String {
        let value = Double(cents) / 100
        let amount = Money.total(abs(value), language: language)
        return value <= -0.5 ? "−" + amount : amount
    }

    /// A change in whole euros with its sign: "+€897", "−€250"; "€0" has none.
    static func signed(_ cents: Int, language: AppLanguage = .current) -> String {
        Money.signedTotal(Double(cents) / 100, language: language)
    }

    /// A balance to the cent (the month's card and the account rows), its minus before the currency: "€5,452.30",
    /// "−€120.00" / "−120,00 €".
    static func preciseBalance(_ cents: Int, language: AppLanguage = .current) -> String {
        let amount = Money.precise(Double(abs(cents)) / 100, language: language)
        return cents < 0 ? "−" + amount : amount
    }

    /// A change to the cent with its sign: "+€41.50", "−€250.00"; "€0.00" has none.
    static func preciseSigned(_ cents: Int, language: AppLanguage = .current) -> String {
        let amount = Money.precise(Double(abs(cents)) / 100, language: language)
        return cents == 0 ? amount : (cents < 0 ? "−" : "+") + amount
    }

    /// A sum that is always money moved one way (paid in, out, in), to the cent: "€250.00".
    static func preciseAmount(_ cents: Int, language: AppLanguage = .current) -> String {
        Money.precise(Double(abs(cents)) / 100, language: language)
    }

    /// VoiceOver, to the cent: "plus €41.50", "minus €250.00", "€0.00".
    static func spokenPrecise(_ cents: Int, language: AppLanguage = .current) -> String {
        let amount = preciseAmount(cents, language: language)
        guard cents != 0 else { return amount }
        return cents > 0 ? language.string("plus \(amount)") : language.string("minus \(amount)")
    }
}

extension DashboardStore {
    /// The Accounts page of the dashboard shown; nil while there is none or its accounts are unavailable.
    func accountsPage(language: AppLanguage = .current) -> AccountsPage? {
        guard let dashboard else { return nil }
        let catalog = phone?.catalog
        let savings = catalog?.category(CategoryCatalog.savings)?.name(in: language)
            ?? language.string("Savings & investing")
        let ownTransfers = catalog?.category(CategoryCatalog.ownTransfers)?.name(in: language)
            ?? language.string("Own transfers")
        return AccountsPage(dashboard.accounts, names: dashboard.accountNames,
                            typedBalances: dashboard.typedBalanceAccounts, months: dashboard.months, savings: savings,
                            ownTransfers: ownTransfers, language: language)
    }
}
