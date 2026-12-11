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

    /// The line above Leave out / Take back in (brief 426d): what the button does to the import's payments. There is no
    /// confirmation, as taking it back in undoes leaving it out.
    static func transition(_ entry: ImportListEntry, language: AppLanguage = .current) -> String {
        let moving = entry.transitionCount, all = entry.memberCount
        if all == 0 { return language.string("It has no payments.") }
        if entry.record.isLeftOut {
            if moving == 0 { return language.string("Its payments count already: other imports have them too.") }
            if moving < all {
                return language.string("Taking it back in brings \(moving) of its \(all) payments back into the numbers. Other imports already count the rest.")
            }
            return all == 1 ? language.string("Taking it back in brings its payment back into the numbers.")
                : language.string("Taking it back in brings all \(all) of its payments back into the numbers.")
        }
        if moving == 0 { return language.string("Its payments stay in the numbers when it is left out: other imports have them too.") }
        if moving < all {
            return language.string("Leaving it out takes \(moving) of its \(all) payments out of the numbers. Other imports keep the rest in.")
        }
        return all == 1 ? language.string("Leaving it out takes its payment out of the numbers.")
            : language.string("Leaving it out takes all \(all) of its payments out of the numbers.")
    }

    /// The list's problem lines at its top (brief 426d): payments whose imports can't be read, which stay outside the
    /// numbers; and balances that can't be read, which block an export.
    static func damagedMemberships(_ count: Int, language: AppLanguage = .current) -> String {
        count == 1 ? language.string("1 payment is outside the numbers: which import it came from can’t be read.")
            : language.string("\(count) payments are outside the numbers: which imports they came from can’t be read.")
    }

    static func unreadableBalances(_ count: Int, language: AppLanguage = .current) -> String {
        count == 1 ? language.string("Export is blocked: a balance can’t be read on 1 entry.")
            : language.string("Export is blocked: balances can’t be read on \(count) entries.")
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

    /// Removing a copy (the check after an import): what happens to the payments, as the deletion says it, then, when the
    /// payment kept was outside the numbers and the copy's import brings it in, that it comes back with what hangs on it.
    static func merge(_ plan: ImportMergePlan, list: PhoneCategoryList?, language: AppLanguage) -> [String] {
        var lines = deletion(plan.effects, earlier: false, language: language).items
        if let returning = plan.reactivation {
            let payment = returning.payment
            let category = payment.category.flatMap { list?.name(of: $0) } ?? language.string("Not sorted")
            let details = [payment.place, amount(payment, language: language), category].joined(separator: " · ")
            lines.append(language.string("The payment you keep comes back into the numbers: \(details)."))
            if let receipt = returning.joinedReceipt {
                let receiptDetails = [receipt.shop ?? "", ReceiptPageWording.amount(receipt, language: language)]
                    .filter { !$0.isEmpty }.joined(separator: " · ")
                lines.append(language.string("Its receipt comes back with it: \(receiptDetails)."))
            }
            let paybacks = returning.paybacks.count
            if paybacks > 0 {
                if payment.amountValue < 0 {
                    lines.append(paybacks == 1 ? language.string("1 payment that paid it back counts against it again.")
                        : language.string("\(paybacks) payments that paid it back count against it again."))
                } else {
                    lines.append(paybacks == 1 ? language.string("It pays back 1 expense again.")
                        : language.string("It pays back \(paybacks) expenses again."))
                }
            }
            let paidFrom = returning.paidFromReceipts.count
            if paidFrom == 1 { lines.append(language.string("1 cash entry is paid from it again.")) }
            else if paidFrom > 1 { lines.append(language.string("\(paidFrom) cash entries are paid from it again.")) }
            let notFixed = returning.fixedCostMarks.count { $0.side == .expenses }
            let notRegular = returning.fixedCostMarks.count - notFixed
            if notFixed > 0 { lines.append(language.string("It is taken out of fixed costs again, as you chose.")) }
            if notRegular > 0 { lines.append(language.string("It is taken out of regular income again, as you chose.")) }
        }
        return lines
    }

    /// Deleting an import (brief 426d's words): each line says what happens to the person's payments and what hangs on
    /// them, in one short sentence; the plan's figures only.
    static func deletion(_ plan: ImportDeletionPlan, earlier: Bool, language: AppLanguage = .current) -> Deletion {
        var lines: [String] = []
        let staying = plan.retainedCounted.count
        if staying == 1 { lines.append(language.string("1 payment stays in the numbers: another import has it too.")) }
        else if staying > 1 {
            lines.append(language.string("\(staying) payments stay in the numbers: another import has them too."))
        }
        // Every kept payment that only left-out imports have; those of them that count now are named below.
        let keptOut = plan.retainedLeftOut.count
        if keptOut == 1 {
            lines.append(language.string("1 payment is kept outside the numbers: only left-out imports have it."))
        } else if keptOut > 1 {
            lines.append(language.string("\(keptOut) payments are kept outside the numbers: only left-out imports have them."))
        }
        let leaving = plan.newlyLeftOut.count
        if leaving > 0 {
            lines.append(leaving == 1 ? language.string("1 payment leaves the numbers: only left-out imports still have it.")
                : language.string("\(leaving) payments leave the numbers: only left-out imports still have them."))
            lines += plan.newlyLeftOutRows.map { payment in
                [ReceiptPageWording.shortDate(payment.bookingDate, language: language), payment.place,
                 amount(payment, language: language)].joined(separator: " · ")
            }
        }
        if plan.provisionalReceipts == 1 {
            lines.append(language.string("1 receipt counts as spending on its own while it waits."))
        } else if plan.provisionalReceipts > 1 {
            lines.append(language.string("\(plan.provisionalReceipts) receipts count as spending on their own while they wait."))
        }
        if plan.losesTypedBalance { lines.append(language.string("The balance you typed for this account is removed.")) }
        // Each payment a receipt's "None of these" turned down: one answer turns down every payment it was offered, so
        // the count is of payments, not of answers (review of 426d, #7), and a payment two receipts turned down counts
        // once (fix round 2, #3).
        if plan.declinedPayments == 1 {
            lines.append(language.string("1 payment you turned down with “None of these” is forgotten."))
        } else if plan.declinedPayments > 1 {
            lines.append(language.string("\(plan.declinedPayments) payments you turned down with “None of these” are forgotten."))
        }
        if plan.categories == 1 { lines.append(language.string("The category you chose for 1 payment is lost.")) }
        else if plan.categories > 1 {
            lines.append(language.string("The categories you chose for \(plan.categories) payments are lost."))
        }
        if plan.names == 1 { lines.append(language.string("The name you gave 1 payment is lost.")) }
        else if plan.names > 1 { lines.append(language.string("The names you gave \(plan.names) payments are lost.")) }
        if plan.joinedReceipts == 1 { lines.append(language.string("1 receipt waits for its payment again.")) }
        else if plan.joinedReceipts > 1 { lines.append(language.string("\(plan.joinedReceipts) receipts wait for a payment again.")) }
        if plan.paidFromReferences == 1 {
            lines.append(language.string("1 cash entry goes back to Automatic for Paid from."))
        } else if plan.paidFromReferences > 1 {
            lines.append(language.string("\(plan.paidFromReferences) cash entries go back to Automatic for Paid from."))
        }
        if plan.paybacks == 1 { lines.append(language.string("1 payback link is removed.")) }
        else if plan.paybacks > 1 { lines.append(language.string("\(plan.paybacks) payback links are removed.")) }
        if plan.fixedCostMarks == 1 {
            lines.append(language.string("1 choice you made on fixed costs or regular income is removed."))
        } else if plan.fixedCostMarks > 1 {
            lines.append(language.string("\(plan.fixedCostMarks) choices you made on fixed costs or regular income are removed."))
        }
        if plan.resortedPaybacks.count == 1 {
            lines.append(language.string("Sorting the remaining payments removes 1 payback link."))
        } else if !plan.resortedPaybacks.isEmpty {
            lines.append(language.string("Sorting the remaining payments removes \(plan.resortedPaybacks.count) payback links."))
        }
        if plan.resorted == 1 { lines.append(language.string("1 payment in another import changes category.")) }
        else if plan.resorted > 1 { lines.append(language.string("\(plan.resorted) payments in other imports change category.")) }
        return Deletion(
            headline: plan.deleted.isEmpty ? language.string("Only the import goes: no payment is deleted.")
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
