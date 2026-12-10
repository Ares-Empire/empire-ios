import Testing
@testable import Aresium

@MainActor
struct ReceiptJoinTests {
    private let exact = ("27.10.2026", "MUSTERMARKT LINDE", "Kartenzahlung", -2765)
    private let extra = ("26.10.2026", "MUSTERMARKT LINDE", "Kartenzahlung", -4765)

    private func draft(total: Double = 27.65, method: ReceiptMethod = .card) -> ReceiptDraft {
        ReceiptDraft(date: "2026-10-26", shop: "MUSTERMARKT LINDE", total: total, currency: "EUR", method: method,
                     category: "groceries", categorySource: .starter, rows: [], from: "text")
    }

    private func phone() async throws -> PhoneBackend {
        try await PhoneTest.backend(chosen: ["groceries"])
    }

    @Test func aListCannotReplaceAnImportsJoin() async throws {
        let phone = try await phone()
        _ = try await phone.saveReceipt(draft())
        _ = try await phone.importFiles([PhoneTest.vrBank([extra])])
        let waiting = try #require(phone.receiptQuestions.first?.receipt)
        let page = ReceiptPageModel(id: waiting.id, phone: phone, changed: {})
        #expect(await page.loadJoinOptions())
        let stale = try #require(page.joinList?.options.first?.id)
        let results = try await phone.importFiles([PhoneTest.vrBank([exact])])
        let joined = try #require(try await phone.receipt(waiting.id))
        let payments = try await phone.ledger.payments()
        #expect(results.first?.receiptsJoined == 1 && joined.state == .joined && joined.paymentID != stale)
        #expect(await page.join(stale), "the list closes")
        #expect(page.notice == "This receipt already belongs to a bank payment. Nothing was changed.")
        #expect(page.receipt == joined && page.payment?.id == joined.paymentID && page.joinList == nil)
        #expect(try await phone.receipt(waiting.id) == joined)
        #expect(try await phone.ledger.payments() == payments)
    }

    @Test func aListReloadsWithoutAPaymentAnotherReceiptTook() async throws {
        let phone = try await phone()
        let waiting = draft().receipt()
        let other = draft().receipt()
        _ = try await phone.importFiles([PhoneTest.vrBank([exact, ("26.10.2026", "MUSTERMARKT LINDE", "Kartenzahlung", -2765)])])
        try await phone.ledger.addReceipt(waiting)
        try await phone.ledger.addReceipt(other)
        let page = ReceiptPageModel(id: waiting.id, phone: phone, changed: {})
        #expect(await page.loadJoinOptions())
        let list = try #require(page.joinList)
        let taken = try #require(list.options.first?.id)
        let free = try #require(list.options.last?.id)
        #expect(taken != free)
        try await phone.join(receipt: other, to: taken)
        #expect(!(await page.join(taken)), "the list stays open")
        #expect(page.joinList?.refusal == .taken && page.joinList?.options.map(\.id) == [free])
        #expect(try await phone.receipt(waiting.id)?.state == .waiting)
        #expect(try await phone.receipt(other.id)?.paymentID == taken)
        #expect(await page.join(free))
        #expect(page.receipt?.paymentID == free)
    }

    @Test(arguments: [true, false])
    func aPersonsChoiceWinsDuringImport(answering: Bool) async throws {
        let phone = try await phone()
        _ = try await phone.saveReceipt(draft())
        _ = try await phone.importFiles([PhoneTest.vrBank([extra])])
        let question = try #require(phone.receiptQuestions.first)
        let chosen = try #require(question.options.first?.id)
        phone.beforeReceiptJoin = { receipt, exact in
            #expect(receipt.id == question.id && exact != chosen)
            if answering {
                #expect(try await phone.answer(question, with: chosen) == .joined)
            } else {
                try await phone.join(receipt: receipt, to: chosen)
            }
        }
        let results = try await phone.importFiles([PhoneTest.vrBank([exact])])
        #expect(results.first?.added == 1 && results.first?.receiptsJoined == 0)
        #expect(try await phone.receipt(question.id)?.paymentID == chosen)
        #expect(phone.receiptQuestions.isEmpty)
        let unused = try #require(try await phone.ledger.payments().first { $0.id != chosen })
        #expect(unused.categorySource != .receipt)
        phone.beforeReceiptJoin = nil
    }

    @Test(arguments: [true, false])
    func saveAndEditMatchAgainWhenAPaymentWasTaken(editing: Bool) async throws {
        let phone = try await phone()
        _ = try await phone.importFiles([PhoneTest.vrBank([exact, extra])])
        let other = draft().receipt()
        try await phone.ledger.addReceipt(other)
        let before = draft(method: .cash).receipt()
        if editing { try await phone.ledger.addReceipt(before) }
        phone.beforeReceiptJoin = { receipt, exact in
            #expect(!editing || receipt.id == before.id)
            try await phone.join(receipt: other, to: exact)
        }
        let saved = try await (editing ? phone.updateReceipt(before.id, with: draft()) : phone.saveReceipt(draft()))
        guard case .question(let question) = saved else { Issue.record("The remaining payment should be offered"); return }
        #expect(question.options.map(\.payment.amountValue) == [-47.65])
        #expect(try await phone.receipt(question.id)?.state == .waiting)
        #expect(try await phone.receipt(other.id)?.state == .joined)
        phone.beforeReceiptJoin = nil
    }

    @Test func aDeclineDuringImportPreventsAnAutomaticJoin() async throws {
        let phone = try await phone()
        _ = try await phone.saveReceipt(draft())
        let second = ("26.10.2026", "MUSTERMARKT LINDE", "Kartenzahlung", -2765)
        let attempt = ImportAttempt(file: PhoneTest.vrBank([exact, second]))
        phone.beforeSort = { throw PhoneWork.Failure() }
        _ = try await phone.importFiles(attempts: [attempt])
        phone.beforeSort = nil
        _ = try await phone.matchWaitingReceipts()
        let question = try #require(phone.receiptQuestions.first)
        let taken = try #require(question.options.first?.id)
        let other = draft().receipt()
        try await phone.ledger.addReceipt(other)
        try await phone.join(receipt: other, to: taken)
        let available = try #require(question.options.last?.id)
        phone.beforeReceiptJoin = { receipt, exact in
            #expect(receipt.id == question.id && exact == available)
            let answer = try await phone.answer(question, with: nil)
            #expect(answer == .declined)
        }
        let results = try await phone.importFiles(attempts: [attempt])
        let updated = try #require(try await phone.receipt(question.id))
        #expect(results.first?.added == 2 && results.first?.receiptsJoined == 0)
        #expect(updated.state == .waiting && updated.declined == question.options.map(\.id) && phone.receiptQuestions.isEmpty)
        try await phone.join(receipt: updated, to: available)
        #expect(try await phone.receipt(question.id)?.paymentID == available)
        #expect(try await phone.receipt(question.id)?.declined == [taken])
        phone.beforeReceiptJoin = nil
    }

    @Test(arguments: [true, false])
    func importSucceedsWhenTheReceiptIsDeletedOrBecomesCash(deleting: Bool) async throws {
        let phone = try await phone()
        _ = try await phone.saveReceipt(draft())
        let cash = draft(method: .cash)
        phone.beforeReceiptJoin = { receipt, _ in
            if deleting { try await phone.deleteReceipt(receipt.id) }
            else { #expect(try await phone.updateReceipt(receipt.id, with: cash) == .cash) }
        }
        let results = try await phone.importFiles([PhoneTest.vrBank([exact])])
        #expect(results.first?.added == 1 && results.first?.receiptsJoined == 0 && results.first?.error == nil)
        #expect(try await phone.ledger.payments().count == 1)
        #expect(try await phone.receipts().map(\.state) == (deleting ? [] : [.cash]))
        #expect(try await phone.receipts().allSatisfy { $0.paymentID == nil })
        phone.beforeReceiptJoin = nil
    }

    @Test(arguments: [true, false])
    func anEditedPurchaseDiscardsItsQuestionAndRejectsLateAnswers(choosing: Bool) async throws {
        let phone = try await phone()
        _ = try await phone.saveReceipt(draft())
        _ = try await phone.importFiles([PhoneTest.vrBank([extra])])
        let question = try #require(phone.receiptQuestions.first)
        let edited = draft(total: 100)
        _ = try await phone.updateReceipt(question.id, with: edited)
        #expect(phone.receiptQuestions.isEmpty)
        let answer = try await phone.answer(question, with: choosing ? question.options.first?.id : nil)
        #expect(answer == .refused(.changed, nil))
        let stored = try #require(try await phone.receipt(question.id))
        #expect(stored.totalValue == 100 && stored.paymentID == nil && stored.declined.isEmpty)
    }

    @Test func aShopCorrectionKeepsAJoinMadeDuringTheEdit() async throws {
        let phone = try await phone()
        _ = try await phone.saveReceipt(draft())
        let waiting = try #require(try await phone.receipts().first)
        let importFile = PhoneTest.vrBank([exact])
        phone.beforeWork = { work in
            guard work == .updateReceipt else { return }
            let results = try await phone.importFiles([importFile])
            #expect(results.first?.receiptsJoined == 1)
        }
        var correction = draft()
        correction.shop = "Mustermarkt Linde"
        #expect(try await phone.updateReceipt(waiting.id, with: correction) == .updated)
        let stored = try #require(try await phone.receipt(waiting.id))
        #expect(stored.shop == "Mustermarkt Linde" && stored.state == .joined)
        #expect(try await phone.ledger.payments().first?.id == stored.paymentID)
        phone.beforeWork = nil
    }

    @Test func aChangedPurchaseCanReplaceAnOpenQuestionWhileItsAnswerIsBeingChecked() async throws {
        let phone = try await phone()
        _ = try await phone.saveReceipt(draft())
        _ = try await phone.importFiles([PhoneTest.vrBank([extra])])
        let first = try #require(phone.receiptQuestions.first)
        let offered = try #require(first.options.first?.id)
        let edited = draft(total: 30)
        phone.beforeWork = { work in
            guard work == .answerReceipt else { return }
            phone.beforeWork = nil
            _ = try await phone.updateReceipt(first.id, with: edited)
        }
        let answer = try await phone.answer(first, with: offered)
        let next = try #require(answer.question)
        #expect(next.refusal == .changed && next.receipt.totalValue == 30)
        #expect(next.presentationID == first.presentationID && phone.receiptQuestions == [next])
        #expect(try await phone.receipt(first.id)?.paymentID == nil)
        #expect(try await phone.answer(next, with: offered) == .joined)
    }

    @Test func anAutomaticJoinStopsAfterThreeRefusals() async throws {
        let phone = try await phone()
        let amounts = [-2765, -3000, -3300, -3700]
        let rows = amounts.map { ("27.10.2026", "MUSTERMARKT LINDE", "Kartenzahlung", $0) }
        _ = try await phone.importFiles([PhoneTest.vrBank(rows)])
        let totals = [30.0, 33.0, 37.0]
        var attempts = 0
        phone.beforeReceiptJoin = { receipt, _ in
            defer { attempts += 1 }
            let total = try #require(totals.indices.contains(attempts) ? totals[attempts] : nil)
            var changed = receipt
            changed.total = ReceiptAmount.stored(total)
            try await phone.ledger.updateReceipt(changed)
        }
        #expect(try await phone.saveReceipt(draft()) == .waiting)
        #expect(attempts == 3)
        #expect(try await phone.receipts().first?.state == .waiting)
        phone.beforeReceiptJoin = nil
    }

    @Test(arguments: [
        (ReceiptRefusal.taken, true, "That payment belongs to another receipt now. Choose another one.",
         "Diese Buchung gehört jetzt zu einem anderen Beleg. Wähle eine andere."),
        (.taken, false, "That payment belongs to another receipt now. Nothing was joined.",
         "Diese Buchung gehört jetzt zu einem anderen Beleg. Es wurde nichts verbunden."),
        (.changed, true, "This receipt was changed in the meantime. These payments fit it now.",
         "Dieser Beleg wurde inzwischen geändert. Diese Buchungen passen jetzt zu ihm."),
        (.changed, false, "This receipt was changed in the meantime. Nothing was joined.",
         "Dieser Beleg wurde inzwischen geändert. Es wurde nichts verbunden."),
        (.joined, false, "This receipt already belongs to a bank payment. Nothing was changed.",
         "Dieser Beleg gehört schon zu einer Buchung. Es wurde nichts geändert.")
    ])
    func refusalWording(reason: ReceiptRefusal, hasOptions: Bool, english: String, german: String) {
        #expect(ReceiptWording.refused(reason, hasOptions: hasOptions, language: .english) == english)
        #expect(ReceiptWording.refused(reason, hasOptions: hasOptions, language: .german) == german)
    }
}

extension ReceiptJoinTests {
    @Test func automaticMatchingUsesOmittedBookingButManualJoinCannotChooseIt() async throws {
        let phone = try await phone()
        let attempt = ImportAttempt(file: PhoneTest.vrBank([exact]))
        let result = try #require(try await phone.importFiles(attempts: [attempt]).first)
        let id = try #require(result.newIDs.first)
        #expect(try await phone.dashboard().total.expense == 27.65)
        try await phone.setImportLeftOut(attempt.id, to: true)
        let manual = draft().receipt()
        try await phone.ledger.addReceipt(manual)
        #expect(try await phone.joinOptions(for: manual.id)?.options.isEmpty != false)
        #expect(try await phone.join(receipt: manual, to: id) == .refused(.changed))
        try await phone.ledger.deleteReceipt(manual.id)
        let saved = try await phone.saveReceipt(draft())
        guard case let .joined(payment, _) = saved else { Issue.record("Expected an automatic join"); return }
        #expect(payment.id == id)
        #expect(try await phone.dashboard().total.expense == 0)
        let plan = try await phone.deletionPlan(attempt.id)
        #expect(plan.provisionalReceipts == 1)
        try await phone.setImportLeftOut(attempt.id, to: false)
        #expect(try await phone.dashboard().total.expense == 27.65)
        #expect(try await phone.dashboard().transactions.map(\.id) == [id])
    }
}

extension ReceiptJoinTests {
    @Test func anImportEditRetiresAnOlderReceiptQuestionEvenAfterTakeBack() async throws {
        let phone = try await phone()
        _ = try await phone.saveReceipt(draft())
        let attempt = ImportAttempt(file: PhoneTest.vrBank([extra]))
        _ = try await phone.importFiles(attempts: [attempt])
        let question = try #require(phone.receiptQuestions.first)
        let candidate = try #require(question.options.first?.id)
        try await phone.setImportLeftOut(attempt.id, to: true)
        try await phone.setImportLeftOut(attempt.id, to: false)
        guard case let .refused(reason, next) = try await phone.answer(question, with: candidate) else {
            Issue.record("Expected a renewed receipt question")
            return
        }
        #expect(reason == .changed && next?.options.map(\.id) == [candidate])
        #expect(try await phone.receipt(question.id)?.paymentID == nil)
    }
}
