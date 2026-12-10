import Foundation
import Observation

/// The names of the imports in one history (brief 400): the day each came in, "Import 14 Nov 2026"; on a day with more
/// than one import each carries its time as well, "Import 14 Nov 2026, 17:52"; imports in the same minute, which would
/// still share a name, are told apart in the order they came in: the first keeps the name, the next are "… (2)",
/// "… (3)". Made from the whole history at once, so the list, an import's page and the check name each import alike.
/// Days and minutes are the iPhone's own (`timeZone`), as the names show them.
nonisolated struct ImportNames: Sendable {
    let timeZone: TimeZone
    /// The days (their start) on which more than one import came in.
    private let sharedDays: Set<Date>
    /// The imports after the first in their minute: 2, 3, …
    private let numbers: [UUID: Int]

    init(_ records: [LedgerImport], timeZone: TimeZone = .current) {
        self.timeZone = timeZone
        let calendar = ImportPresentation.calendar(in: timeZone)
        // In the order they came in; two at the very same instant (not seen) in the order of their ids, so every screen
        // numbers them alike.
        let imports = records.filter { !$0.earlier }
            .sorted { ($0.importedAt, $0.id.uuidString) < ($1.importedAt, $1.id.uuidString) }
        var perDay: [Date: Int] = [:]
        var perMinute: [DateComponents: Int] = [:]
        var numbers: [UUID: Int] = [:]
        for record in imports {
            perDay[calendar.startOfDay(for: record.importedAt), default: 0] += 1
            // A name shows the day and, where the day is shared, the minute: the same minute is the same name (also in
            // the hour that repeats when the clocks go back).
            let minute = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: record.importedAt)
            let count = perMinute[minute, default: 0] + 1
            perMinute[minute] = count
            if count > 1 { numbers[record.id] = count }
        }
        sharedDays = Set(perDay.filter { $0.value > 1 }.keys)
        self.numbers = numbers
    }

    /// "Import 14 Nov 2026" (German "Import 14. Nov. 2026"), "Import 14 Nov 2026, 17:52", "Import 14 Nov 2026, 17:52 (2)",
    /// or "Earlier imports".
    func title(_ record: LedgerImport, language: AppLanguage = .current) -> String {
        if record.earlier { return language.string("Earlier imports") }
        let style = ImportPresentation.dateStyle(language: language, timeZone: timeZone)
        let day = record.importedAt.formatted(style.day().month(.abbreviated).year())
        let calendar = ImportPresentation.calendar(in: timeZone)
        guard sharedDays.contains(calendar.startOfDay(for: record.importedAt)) else {
            return language.string("Import \(day)")
        }
        let time = record.importedAt.formatted(style.hour().minute())
        let name = language.string("Import \(day), \(time)")
        return numbers[record.id].map { "\(name) (\($0))" } ?? name
    }
}

nonisolated enum ImportPresentation {
    fileprivate static func calendar(in timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    fileprivate static func dateStyle(language: AppLanguage, timeZone: TimeZone) -> Date.FormatStyle {
        Date.FormatStyle(locale: language.locale, calendar: calendar(in: timeZone), timeZone: timeZone)
    }

    static func date(_ record: LedgerImport, language: AppLanguage = .current) -> String {
        record.importedAt.formatted(dateStyle(language: language, timeZone: .current)
            .day().month(.abbreviated).year().hour().minute())
    }

    /// When the file came in, with its exact time (an import's page).
    static func imported(_ record: LedgerImport, language: AppLanguage = .current) -> String {
        language.string("Imported \(date(record, language: language))")
    }

    /// The bookings' days in short dates, without weekdays: "3–5 Feb 2026", "28 Dec 2025 – 5 Feb 2026", or one date
    /// for a single day.
    static func range(_ entry: ImportListEntry, language: AppLanguage = .current) -> String? {
        guard let first = entry.firstDay.flatMap({ ReceiptDay.date($0) }) else { return nil }
        let calendar = ReceiptDay.calendar
        guard let last = entry.lastDay.flatMap({ ReceiptDay.date($0) }), !calendar.isDate(first, inSameDayAs: last),
              first < last
        else {
            return first.formatted(Date.FormatStyle(date: .omitted, time: .omitted, locale: language.locale,
                                                    calendar: calendar, timeZone: calendar.timeZone)
                .day().month(.abbreviated).year())
        }
        return (first..<last).formatted(Date.IntervalFormatStyle(locale: language.locale, calendar: calendar,
                                                                 timeZone: calendar.timeZone)
            .day().month(.abbreviated).year())
    }

    /// An import's quiet line: the account and the bookings' days, "VR Bank · 3–5 Feb 2026".
    static func place(_ entry: ImportListEntry, language: AppLanguage = .current) -> String {
        [entry.accountName, range(entry, language: language)].compactMap { $0 }.filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    /// What the file brought when it was imported (never changes): "23 new · 12 already there · 1 marked at import".
    static func counts(_ record: LedgerImport, language: AppLanguage = .current) -> String {
        let counts = language.string("\(record.newCount) new · \(record.alreadyCount) already there")
        guard record.markedCount > 0 else { return counts }
        return counts + " · " + language.string("\(record.markedCount) marked at import")
    }

    static func transition(_ entry: ImportListEntry, language: AppLanguage = .current) -> String {
        if entry.record.isLeftOut {
            return language.string("\(entry.transitionCount) of \(entry.memberCount) payments return to the numbers.")
        }
        return language.string("\(entry.transitionCount) of \(entry.memberCount) payments leave the numbers.")
    }

    static func openChecks(_ count: Int, language: AppLanguage = .current) -> String {
        count == 1 ? language.string("1 payment to check") : language.string("\(count) payments to check")
    }

    /// The line under "N payments to check" where it leads to the check (the dashboard, an import's page).
    static func checkLine(language: AppLanguage = .current) -> String {
        language.string("Same day and amount as a payment you already have.")
    }

    struct BookingField: Identifiable {
        let id: ImportBookingEvidence.Field
        let label: String
        let value: String
    }

    /// Where a payment of the check came from, by the import's name: "From Import 6 Dec 2026" / "From earlier imports".
    static func source(_ record: LedgerImport?, names: ImportNames, language: AppLanguage) -> String? {
        guard let record else { return nil }
        if record.earlier { return language.string("From earlier imports") }
        let name = names.title(record, language: language)
        return language.string("From \(name)")
    }

    static func differences(_ fields: Set<ImportBookingEvidence.Field>, language: AppLanguage) -> String {
        if fields.isEmpty { return language.string("The booking details shown are the same.") }
        return ImportBookingEvidence.Field.allCases.filter(fields.contains).map { field in
            switch field {
            case .day: language.string("Other day")
            case .amount: language.string("Other amount")
            case .counterparty: language.string("Other name")
            case .iban: language.string("Other IBAN")
            case .reference: language.string("Other reference")
            case .balance: language.string("Other balance")
            case .text: language.string("Other description")
            }
        }.joined(separator: " · ")
    }

    /// Every detail that differs between the new payment and any of its candidates: the new payment's card shows these
    /// (a missing one as "—") and sets them apart.
    static func differences(of mark: ImportMark) -> Set<ImportBookingEvidence.Field> {
        mark.candidates.reduce(into: Set<ImportBookingEvidence.Field>()) { $0.formUnion($1.differences) }
    }

    /// An import's page in labelled lines: the account, the bookings' days and what the file brought when imported.
    static func facts(_ entry: ImportListEntry, language: AppLanguage = .current) -> [(label: String, value: String)] {
        var facts = [(label: language.string("Account"), value: bookingPart(entry.accountName))]
        if let range = range(entry, language: language) { facts.append((language.string("Bookings"), range)) }
        if !entry.record.earlier {
            facts.append((language.string("When imported"), counts(entry.record, language: language)))
        }
        return facts
    }

    static func conflict(_ fields: [ImportBookingEvidence.Field], language: AppLanguage = .current) -> String {
        let names = fields.map { label($0, language: language) }.joined(separator: ", ")
        return language.string("These details disagree: \(names). Keep both payments.")
    }

    static func fields(_ payment: LedgerPayment, comparing differences: Set<ImportBookingEvidence.Field>,
                       language: AppLanguage) -> [BookingField] {
        let evidence = ImportBookingEvidence(payment)
        let reference = evidence.references.isEmpty ? nil : evidence.references.sorted().joined(separator: " · ")
        let balances = evidence.shownBalances.map {
            ReceiptAmount.shown(NSDecimalNumber(decimal: $0).doubleValue, currency: payment.currency, language: language)
        }
        let balance = balances.isEmpty ? nil : balances.joined(separator: " · ")
        let values: [(ImportBookingEvidence.Field, String?)] = [
            (.day, ReceiptDay.date(payment.bookingDate) == nil ? payment.bookingDate
                : ReceiptPageWording.shortDate(payment.bookingDate, language: language)),
            (.amount, amount(payment, language: language)), (.counterparty, payment.counterparty ?? "—"),
            (.iban, evidence.iban.isEmpty ? nil : evidence.iban), (.reference, reference), (.balance, balance),
            (.text, payment.text)
        ]
        return values.compactMap { field, value in
            guard value != nil || differences.contains(field) else { return nil }
            return BookingField(id: field, label: label(field, language: language), value: bookingPart(value))
        }
    }

    private static func label(_ field: ImportBookingEvidence.Field, language: AppLanguage) -> String {
        switch field {
        case .day: language.string("Booking date")
        case .amount: language.string("Amount")
        case .counterparty: language.string("Counterparty")
        case .iban: language.string("IBAN")
        case .reference: language.string("End-to-end reference")
        case .balance: language.string("Balance after booking")
        case .text: language.string("Description")
        }
    }

    static func bookingPart(_ value: String?) -> String {
        guard let value else { return "—" }
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty || ["(NO DESCRIPTION)", "NOTPROVIDED"].contains(text.uppercased()) { return "—" }
        return text
    }

    static func amount(_ payment: LedgerPayment, language: AppLanguage = .current) -> String {
        ForeignMoney.payment(payment.amountValue, currency: payment.currency, language: language)
    }

    /// The deletion's confirmation in words: the headline (what is deleted, or that only the entry goes), the plan's
    /// other lines as a short list, the warning for "Earlier imports" and the note about the files.
    struct Deletion: Equatable {
        let headline: String
        var items: [String] = []
        var warning: String? = nil
        var note: String? = nil
    }

    static func merge(_ plan: ImportMergePlan, list: PhoneCategoryList?, language: AppLanguage) -> [String] {
        var lines = deletion(plan.effects, earlier: false, language: language).items
        if let returning = plan.reactivation {
            let payment = returning.payment
            let category = payment.category.flatMap { list?.name(of: $0) } ?? language.string("Not sorted")
            lines.append([language.string("Take back in"), payment.place, amount(payment, language: language), category]
                .joined(separator: " · "))
            if let receipt = returning.joinedReceipt {
                lines.append([language.string("Receipt"), receipt.shop ?? "", ReceiptPageWording.amount(receipt, language: language)]
                    .filter { !$0.isEmpty }.joined(separator: " · "))
            }
            if !returning.paybacks.isEmpty {
                let key = payment.amountValue < 0 ? language.string("Paid back") : language.string("Pays back")
                lines.append([key, String(returning.paybacks.count)].joined(separator: " · "))
            }
            if !returning.paidFromReceipts.isEmpty {
                lines.append([language.string("Paid from"), String(returning.paidFromReceipts.count)].joined(separator: " · "))
            }
            if !returning.fixedCostMarks.isEmpty {
                lines.append([language.string("Fixed costs"), String(returning.fixedCostMarks.count)].joined(separator: " · "))
            }
        }
        return lines
    }

    static func deletion(_ plan: ImportDeletionPlan, earlier: Bool, language: AppLanguage = .current) -> Deletion {
        var lines: [String] = []
        if !plan.retainedCounted.isEmpty {
            lines.append(language.string("Payments retained in the numbers: \(plan.retainedCounted.count)."))
        }
        if !plan.retainedLeftOut.isEmpty {
            lines.append(language.string("Payments retained outside the numbers: \(plan.retainedLeftOut.count)."))
        }
        if !plan.newlyLeftOut.isEmpty {
            lines.append(language.string("Payments newly leaving the numbers: \(plan.newlyLeftOut.count)."))
            lines += plan.newlyLeftOutRows.map { payment in
                [ReceiptPageWording.shortDate(payment.bookingDate, language: language), payment.place,
                 amount(payment, language: language)].joined(separator: " · ")
            }
        }
        if plan.provisionalReceipts > 0 {
            lines.append(language.string("Receipts returning as provisional spending: \(plan.provisionalReceipts)."))
        }
        if plan.losesTypedBalance { lines.append(language.string("The account’s typed balance is removed.")) }
        if plan.declinedReferences > 0 {
            lines.append(language.string("Declined receipt matches cleared: \(plan.declinedReferences)."))
        }
        if plan.categories > 0 { lines.append(language.string("Categories you chose on \(plan.categories) will be removed.")) }
        if plan.names > 0 { lines.append(language.string("Names you gave to \(plan.names) will be removed.")) }
        if plan.joinedReceipts == 1 { lines.append(language.string("1 receipt waits for its payment again.")) }
        else if plan.joinedReceipts > 1 { lines.append(language.string("\(plan.joinedReceipts) receipts wait for a payment again.")) }
        if plan.paidFromReferences > 0 { lines.append(language.string("A cash source is cleared on \(plan.paidFromReferences) entries.")) }
        if plan.paybacks > 0 { lines.append(language.string("Payback links removed: \(plan.paybacks).")) }
        if plan.fixedCostMarks > 0 { lines.append(language.string("Fixed-cost marks removed: \(plan.fixedCostMarks).")) }
        if plan.resortedPaybacks.count == 1 {
            lines.append(language.string("Sorting the remaining payments removes 1 payback link."))
        } else if !plan.resortedPaybacks.isEmpty {
            lines.append(language.string("Sorting the remaining payments removes \(plan.resortedPaybacks.count) payback links."))
        }
        if plan.resorted == 1 { lines.append(language.string("1 payment in another import changes category.")) }
        else if plan.resorted > 1 { lines.append(language.string("\(plan.resorted) payments in other imports change category.")) }
        return Deletion(
            headline: plan.deleted.isEmpty ? language.string("The import entry is removed.")
                : plan.deleted.count == 1 ? language.string("1 payment is deleted.")
                : language.string("\(plan.deleted.count) payments are deleted."),
            items: lines,
            warning: earlier ? language.string("This can remove years of bookings for this account.") : nil,
            note: plan.deleted.isEmpty ? nil
                : language.string("Your files stay where they are. Importing them again brings back the payments. Your edits are lost."))
    }
}

@MainActor @Observable
final class ImportDetailModel {
    let phone: PhoneBackend
    let id: UUID
    private(set) var entry: ImportListEntry?
    /// The names of the whole history, as the list gave them.
    private(set) var names: ImportNames
    private(set) var plan: ImportDeletionPlan?
    private(set) var changedPlan = false
    private(set) var working = false
    private(set) var problem: String?

    init(phone: PhoneBackend, entry: ImportListEntry, names: ImportNames) {
        self.phone = phone
        id = entry.id
        self.entry = entry
        self.names = names
    }

    func load() async {
        do {
            let entries = try await phone.ledger.importList()
            names = ImportNames(entries.map(\.record))
            entry = entries.first { $0.id == id }
        }
        catch { problem = error.ledgerFailureMessage }
    }

    func toggleInclusion() async -> Bool {
        guard let entry, !working else { return false }
        working = true
        defer { working = false }
        problem = nil
        do {
            try await phone.setImportLeftOut(id, to: !entry.record.isLeftOut, token: entry.token)
            await load()
            return true
        } catch {
            problem = error.ledgerFailureMessage
            await load()
            return false
        }
    }

    func prepare(changed: Bool = false) async {
        working = true
        defer { working = false }
        plan = nil
        problem = nil
        changedPlan = changed
        do {
            for _ in 0..<3 {
                do {
                    plan = try await phone.deletionPlan(id)
                    return
                } catch BatchChangeError.changed { try Task.checkCancellation() }
            }
            throw BatchChangeError.changed
        } catch { problem = error.ledgerFailureMessage }
    }

    func delete() async -> Bool {
        guard let plan, !working else { return false }
        working = true
        defer { working = false }
        problem = nil
        do {
            try await phone.deleteImport(id, plan: plan)
            return true
        } catch BatchChangeError.changed {
            await prepare(changed: true)
        } catch {
            problem = error.ledgerFailureMessage
        }
        return false
    }

    func cancel() { plan = nil }
}

@MainActor @Observable
final class ImportReviewModel {
    let phone: PhoneBackend
    let importID: UUID?
    private(set) var marks: [ImportMark]?
    private(set) var merge: ImportMergePlan?
    private(set) var names = ImportNames([])
    private(set) var answered = 0
    private(set) var working = false
    private(set) var problem: String?

    init(phone: PhoneBackend, importID: UUID? = nil) {
        self.phone = phone
        self.importID = importID
    }

    func load() async {
        do {
            let review = try await phone.ledger.importReview(in: importID)
            names = review.names
            marks = review.marks
        }
        catch { problem = error.ledgerFailureMessage }
    }

    func prepareMerge(_ markID: String, keeping candidate: String) async {
        working = true
        defer { working = false }
        do { merge = try await phone.mergePlan(markID, keeping: candidate) }
        catch { problem = error.ledgerFailureMessage }
    }

    func cancelMerge() { merge = nil }

    func answer(_ markID: String, keeping candidate: String?, plan: ImportMergePlan? = nil) async -> Bool {
        guard !working else { return false }
        working = true
        defer { working = false }
        problem = nil
        do {
            try await phone.answerImportMark(markID, keeping: candidate, plan: plan)
            answered += 1
        } catch BatchChangeError.changed {
            if let candidate { await prepareMerge(markID, keeping: candidate) }
            problem = String(localized: "The data changed. Review the updated merge.")
        } catch {
            problem = error.ledgerFailureMessage
        }
        await load()
        return marks?.isEmpty == true
    }
}

private extension PhoneLedger {
    func importReview(in importID: UUID?) throws -> (marks: [ImportMark], names: ImportNames) {
        let names = ImportNames(try importRecords())
        return (try importMarks(in: importID), names)
    }
}
