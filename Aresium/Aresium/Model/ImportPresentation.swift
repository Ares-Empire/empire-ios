import Foundation
import Observation

nonisolated enum ImportPresentation {
    static func title(_ record: LedgerImport, language: AppLanguage = .current) -> String {
        if record.earlier { return language.string("Earlier imports") }
        return record.fileName ?? language.string("Imported file")
    }

    static func date(_ record: LedgerImport, language: AppLanguage = .current) -> String {
        record.importedAt.formatted(.dateTime.day().month(.abbreviated).year().hour().minute().locale(language.locale))
    }

    static func range(_ entry: ImportListEntry, language: AppLanguage = .current) -> String? {
        guard let first = PaymentWording.date(entry.firstDay, language: language) else { return nil }
        guard entry.lastDay != entry.firstDay, let last = PaymentWording.date(entry.lastDay, language: language)
        else { return first }
        return "\(first) – \(last)"
    }

    static func counts(_ record: LedgerImport, language: AppLanguage = .current) -> String {
        language.string("When imported: \(record.newCount) new · \(record.alreadyCount) already there")
    }

    static func openChecks(_ count: Int, language: AppLanguage = .current) -> String {
        count == 1 ? language.string("1 payment to check") : language.string("\(count) payments to check")
    }

    struct BookingField: Identifiable {
        let id: ImportBookingEvidence.Field
        let label: String
        let value: String
    }

    static func source(_ record: LedgerImport?, language: AppLanguage) -> String? {
        guard let record else { return nil }
        let name = title(record, language: language)
        return record.earlier ? name : "\(name) · \(date(record, language: language))"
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

    static func conflict(_ fields: [ImportBookingEvidence.Field], language: AppLanguage = .current) -> String {
        let names = fields.map { label($0, language: language) }.joined(separator: ", ")
        return language.string("These details disagree: \(names). Keep both payments.")
    }

    static func fields(_ payment: LedgerPayment, comparing differences: Set<ImportBookingEvidence.Field>,
                       language: AppLanguage) -> [BookingField] {
        let evidence = ImportBookingEvidence(payment)
        let reference = evidence.references.isEmpty ? nil : evidence.references.sorted().joined(separator: " · ")
        let balance = evidence.bankBalance.flatMap(Double.init).map {
            ReceiptAmount.shown($0, currency: payment.currency, language: language)
        }
        let values: [(ImportBookingEvidence.Field, String?)] = [
            (.day, PaymentWording.date(payment.bookingDate, language: language) ?? payment.bookingDate),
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
        if payment.currency == "EUR" { return Money.transaction(payment.amountValue, language: language) }
        let sign = payment.amountValue < 0 ? "−" : "+"
        return sign + ReceiptAmount.shown(abs(payment.amountValue), currency: payment.currency, language: language)
    }

    static func deletion(_ plan: ImportDeletionPlan, earlier: Bool, language: AppLanguage = .current) -> [String] {
        guard !plan.deleted.isEmpty else { return [language.string("Only the entry in the list is removed.")] }
        var lines = [plan.deleted.count == 1 ? language.string("1 payment is deleted.")
                     : language.string("\(plan.deleted.count) payments are deleted.")]
        if plan.shared == 1 { lines.append(language.string("1 payment stays because another import has it.")) }
        else if plan.shared > 1 { lines.append(language.string("\(plan.shared) payments stay because another import has them.")) }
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
        if earlier { lines.append(language.string("This can remove years of bookings for this account.")) }
        lines.append(language.string("Your files stay where they are. Importing them again brings back the payments. Your edits are lost."))
        return lines
    }
}

@MainActor @Observable
final class ImportDetailModel {
    let phone: PhoneBackend
    let id: UUID
    private(set) var entry: ImportListEntry?
    private(set) var plan: ImportDeletionPlan?
    private(set) var changedPlan = false
    private(set) var working = false
    private(set) var problem: String?

    init(phone: PhoneBackend, entry: ImportListEntry) {
        self.phone = phone
        id = entry.id
        self.entry = entry
    }

    func load() async {
        do { entry = try await phone.ledger.importList().first { $0.id == id } }
        catch { problem = error.ledgerFailureMessage }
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
    private(set) var answered = 0
    private(set) var working = false
    private(set) var problem: String?

    init(phone: PhoneBackend, importID: UUID? = nil) {
        self.phone = phone
        self.importID = importID
    }

    func load() async {
        do { marks = try await phone.ledger.importMarks(in: importID) }
        catch { problem = error.ledgerFailureMessage }
    }

    func answer(_ markID: String, keeping candidate: String?) async -> Bool {
        guard !working else { return false }
        working = true
        defer { working = false }
        problem = nil
        do {
            try await phone.answerImportMark(markID, keeping: candidate)
            answered += 1
        } catch {
            problem = error.ledgerFailureMessage
        }
        await load()
        return marks?.isEmpty == true
    }
}
