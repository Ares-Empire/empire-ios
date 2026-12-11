import Foundation
import Testing
@testable import Aresium

/// Brief 426d: Imports in plain words: the deletion's and the merge's lines, the line above Leave out / Take back in and
/// the list's problem lines, each with its plural, in English and German. Made-up plans only.
struct ImportWordingTests {
    // MARK: - deleting an import

    @Test func everyDeletionLineSaysWhatHappensWithItsPlural() {
        var one = Self.plan(deleted: ["a"], categories: 1, names: 1, joined: 1, declined: 1, paidFrom: 1, paybacks: 1,
                            marks: 1, resorted: 1)
        one.retainedCounted = ["b"]
        one.retainedLeftOut = ["c"]
        one.newlyLeftOut = ["c"]
        one.provisionalReceipts = 1
        one.losesTypedBalance = true
        let words = ImportPresentation.deletion(one, earlier: false, language: .english)
        #expect(words.headline == "1 payment is deleted.")
        #expect(words.items == [
            "1 payment stays in the numbers: another import has it too.",
            "1 payment is kept outside the numbers: only left-out imports have it.",
            "1 payment leaves the numbers: only left-out imports still have it.",
            "1 receipt counts as spending on its own while it waits.",
            "The balance you typed for this account is removed.",
            "1 payment you turned down with “None of these” is forgotten.",
            "The category you chose for 1 payment is lost.",
            "The name you gave 1 payment is lost.",
            "1 receipt waits for its payment again.",
            "1 cash entry goes back to Automatic for Paid from.",
            "1 payback link is removed.",
            "1 choice you made on fixed costs or regular income is removed.",
            "1 payment in another import changes category.",
        ])

        var many = Self.plan(deleted: ["a", "b"], categories: 2, names: 3, joined: 2, declined: 2, paidFrom: 2,
                             paybacks: 2, marks: 2, resorted: 2)
        many.retainedCounted = ["c", "d"]
        many.retainedLeftOut = ["e", "f", "g"]
        many.newlyLeftOut = ["e", "f"]
        many.provisionalReceipts = 2
        let plural = ImportPresentation.deletion(many, earlier: true, language: .english)
        #expect(plural.headline == "2 payments are deleted.")
        #expect(plural.items == [
            "2 payments stay in the numbers: another import has them too.",
            "3 payments are kept outside the numbers: only left-out imports have them.",
            "2 payments leave the numbers: only left-out imports still have them.",
            "2 receipts count as spending on their own while they wait.",
            "2 payments you turned down with “None of these” are forgotten.",
            "The categories you chose for 2 payments are lost.",
            "The names you gave 3 payments are lost.",
            "2 receipts wait for a payment again.",
            "2 cash entries go back to Automatic for Paid from.",
            "2 payback links are removed.",
            "2 choices you made on fixed costs or regular income are removed.",
            "2 payments in other imports change category.",
        ])
        #expect(plural.warning == "This can remove years of bookings for this account.")
        #expect(plural.note == "Your files stay where they are. Importing them again brings back the payments. Your edits are lost.")
    }

    @Test func noPaymentDeletedSaysOnlyTheImportGoes() {
        let words = ImportPresentation.deletion(Self.plan(), earlier: false, language: .english)
        #expect(words.headline == "Only the import goes: no payment is deleted.")
        #expect(words.items.isEmpty && words.note == nil && words.warning == nil)
    }

    @Test func germanDeletionLines() {
        var plan = Self.plan(deleted: ["a"], categories: 2, declined: 3)
        plan.retainedCounted = ["b", "c"]
        plan.newlyLeftOut = ["d"]
        plan.retainedLeftOut = ["d"]
        let words = ImportPresentation.deletion(plan, earlier: false, language: .german)
        #expect(words.headline == "1 Buchung wird gelöscht.")
        #expect(words.items == [
            "2 Buchungen zählen weiter mit: Ein anderer Import hat sie auch.",
            "1 Buchung bleibt, zählt aber nicht mit: Nur ausgelassene Importe haben sie.",
            "1 Buchung zählt nicht mehr mit: Nur ausgelassene Importe haben sie noch.",
            "3 Buchungen, die du mit „Keine davon“ abgelehnt hast, werden vergessen.",
            "Die Kategorien, die du für 2 Buchungen gewählt hast, gehen verloren.",
        ])
        plan = Self.plan(deleted: ["a"], declined: 1)
        #expect(ImportPresentation.deletion(plan, earlier: false, language: .german).items
                == ["1 Buchung, die du mit „Keine davon“ abgelehnt hast, wird vergessen."])
    }

    // MARK: - removing a copy

    @Test func theMergeSaysWhatComesBackWithThePaymentKept() throws {
        var effects = Self.plan(categories: 1)
        effects.retainedCounted = ["copy"]
        var kept = LedgerPayment(id: "kept", account: "fictional-bank", source: "bank", externalId: "kept",
                                 bookingDate: "2026-10-01", amount: "-20.00", currency: "EUR", text: "Fictional purchase",
                                 categorySource: .none, extraCategories: [], sequence: 1)
        kept.counterparty = "Fictional Café"
        let returning = ImportMergeReactivation(
            payment: kept, joinedReceipt: nil,
            paybacks: [ImportPaybackRemoval(payer: "p1", expense: "kept"), ImportPaybackRemoval(payer: "p2", expense: "kept")],
            paidFromReceipts: [],
            fixedCostMarks: [FixedCostMark(key: "fictional café", side: .expenses, cadence: .monthly, anchor: "kept")])
        let lines = ImportPresentation.merge(ImportMergePlan(copyID: "copy", candidateID: "kept", effects: effects,
                                                             reactivation: returning), list: nil, language: .english)
        #expect(lines.count == 5)
        #expect(lines[0] == "1 payment stays in the numbers: another import has it too.")
        #expect(lines[1] == "The category you chose for 1 payment is lost.")
        #expect(lines[2].hasPrefix("The payment you keep comes back into the numbers: Fictional Café · "))
        #expect(lines[2].hasSuffix(" · Not sorted."))
        #expect(lines[3] == "2 payments that paid it back count against it again.")
        #expect(lines[4] == "It is taken out of fixed costs again, as you chose.")

        let income = LedgerPayment(id: "in", account: "fictional-bank", source: "bank", externalId: "in",
                               bookingDate: "2026-10-01", amount: "20.00", currency: "EUR", text: "Fictional refund",
                               categorySource: .none, extraCategories: [], sequence: 2)
        let paysBack = ImportMergeReactivation(payment: income, joinedReceipt: nil,
                                               paybacks: [ImportPaybackRemoval(payer: "in", expense: "e1")],
                                               paidFromReceipts: [], fixedCostMarks: [])
        let german = ImportPresentation.merge(ImportMergePlan(copyID: "copy", candidateID: "in", effects: Self.plan(),
                                                              reactivation: paysBack), list: nil, language: .german)
        #expect(german.count == 2)
        #expect(german[0].hasPrefix("Die Buchung, die bleibt, zählt wieder mit: Fictional refund · "))
        #expect(german[1] == "Sie zahlt wieder 1 Ausgabe zurück.")
    }

    // MARK: - leaving an import out

    @Test(arguments: [
        (false, 25, 23, "Leaving it out takes 23 of its 25 payments out of the numbers. Other imports keep the rest in."),
        (false, 25, 25, "Leaving it out takes all 25 of its payments out of the numbers."),
        (false, 1, 1, "Leaving it out takes its payment out of the numbers."),
        (false, 4, 0, "Its payments stay in the numbers when it is left out: other imports have them too."),
        (true, 25, 23, "Taking it back in brings 23 of its 25 payments back into the numbers. Other imports already count the rest."),
        (true, 25, 25, "Taking it back in brings all 25 of its payments back into the numbers."),
        (true, 1, 1, "Taking it back in brings its payment back into the numbers."),
        (true, 4, 0, "Its payments count already: other imports have them too."),
        (true, 0, 0, "It has no payments."),
    ])
    func theLineAboveTheButtonSaysWhatItDoes(leftOut: Bool, members: Int, moving: Int, expected: String) {
        #expect(ImportPresentation.transition(Self.entry(leftOut: leftOut, members: members, moving: moving),
                                              language: .english) == expected)
    }

    @Test func germanLineAboveTheButton() {
        #expect(ImportPresentation.transition(Self.entry(leftOut: false, members: 25, moving: 23), language: .german)
            == "Lässt du ihn aus, zählen 23 seiner 25 Buchungen nicht mehr mit. Die übrigen zählen über andere Importe weiter.")
        #expect(ImportPresentation.transition(Self.entry(leftOut: true, members: 1, moving: 1), language: .german)
            == "Nimmst du ihn wieder auf, zählt seine Buchung wieder mit.")
    }

    // MARK: - the list's problems

    @Test func theListsProblemLinesHaveTheirPlurals() {
        #expect(ImportPresentation.damagedMemberships(1, language: .english)
            == "1 payment is outside the numbers: which import it came from can’t be read.")
        #expect(ImportPresentation.damagedMemberships(3, language: .english)
            == "3 payments are outside the numbers: which imports they came from can’t be read.")
        #expect(ImportPresentation.unreadableBalances(1, language: .english)
            == "Export is blocked: a balance can’t be read on 1 entry.")
        #expect(ImportPresentation.unreadableBalances(4, language: .german)
            == "Exportieren ist blockiert: Bei 4 Einträgen lassen sich Kontostände nicht lesen.")
    }

    // MARK: - made-up plans

    private static func plan(deleted: Set<String> = [], categories: Int = 0, names: Int = 0, joined: Int = 0,
                             declined: Int = 0, paidFrom: Int = 0, paybacks: Int = 0, marks: Int = 0,
                             resorted: Int = 0) -> ImportDeletionPlan {
        ImportDeletionPlan(id: UUID(), token: LedgerRevision(ledger: UUID(), revision: 1), deleted: deleted, shared: 0,
                           categories: categories, names: names, joinedReceipts: joined, declinedReferences: declined,
                           paidFromReferences: paidFrom, paybacks: paybacks, fixedCostMarks: marks, resorted: resorted,
                           resortedPaybacks: [])
    }

    private static func entry(leftOut: Bool, members: Int, moving: Int) -> ImportListEntry {
        var record = LedgerImport(id: UUID(), account: "fictional-bank", fileName: "fictional.csv",
                                  importedAt: Date(timeIntervalSinceReferenceDate: 0), earlier: false, newCount: members,
                                  alreadyCount: 0, markedCount: 0)
        record.isLeftOut = leftOut
        return ImportListEntry(record: record, accountName: "Fictional Bank", firstDay: nil, lastDay: nil, openMarks: 0,
                               memberCount: members, transitionCount: moving)
    }
}
