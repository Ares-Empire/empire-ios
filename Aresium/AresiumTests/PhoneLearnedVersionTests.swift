import Foundation
import Testing
@testable import Aresium

@MainActor
struct PhoneLearnedVersionTests {

    @Test func changedBundleRebuildsCurrentKeysAndNextImportUsesTheNewestCorrection() async throws {
        let defaults = PhoneTest.defaults()
        let engine = try PhonePickerBatchTests.countingEngine(paymentCount: 3)
        let old = try await PhoneCountingTests.backend(chosen: ["groceries", "hobbies"], engine: engine,
                                                       defaults: defaults, version: "old-bundle")
        _ = try await old.importFiles([PhoneTest.vrBank([
            ("02.10.2026", "Fictional Shop", "Old spelling", -2000),
            ("01.10.2026", "Fictional Shop", "Earlier payment imported later", -1000),
            ("02.10.2026", "Fictional Shop", "Same day, later sequence", -3000),
        ])])
        let payments = try await old.ledger.payments()
        for payment in payments {
            try await old.ledger.setCategory(payment.id, category: payment.amountValue == -30 ? "hobbies" : "groceries", source: .manual)
        }
        try await old.ledger.remember(["old shop key with card tail": "hobbies", "absent shop": "groceries"])
        let start = Int(try await engine.version())!
        let updated = PhoneBackend(ledger: old.ledger, engine: engine, defaults: defaults, engineVersion: { "new-bundle" })
        updated.today = { "2026-10-30" }
        try await updated.load()
        #expect(defaults.string(forKey: PhoneBackend.learnedVersionKey) == "new-bundle")
        #expect(Int(try await engine.version()) == start + 1)
        let key = try #require(try await engine.merchantKeys([payments[0].sorting(raw: false)]).first)
        let rules = try await updated.ledger.learned()
        #expect(rules[key] == "hobbies" && rules["old shop key with card tail"] == "hobbies" && rules["absent shop"] == "groceries")
        try await updated.load() // Same version: no migration sort.
        #expect(Int(try await engine.version()) == start + 1)
        _ = try await updated.importFiles([PhoneTest.vrBank([
            ("20.10.2026", "Fictional Shop", "Next purchase", -4000),
        ])])
        let next = try #require(try await updated.ledger.payments().last)
        #expect(next.category == "hobbies" && next.categorySource == .learned)
    }

    @Test func missingVersionMigratesButReceiptAndStructuralCategoriesDoNotTeach() async throws {
        let old = try await PhoneCountingTests.backend(chosen: ["groceries", "hobbies"])
        _ = try await old.importFiles([PhoneTest.vrBank([
            ("01.10.2026", "Fictional Manual Shop", "Purchase", -1000),
            ("02.10.2026", "Fictional Receipt Shop", "Purchase", -2000),
            ("03.10.2026", "Fictional Transfer", "Transfer", -3000),
        ])])
        let payments = try await old.ledger.payments()
        for (payment, source) in zip(payments, [CategorySource.manual, .receipt, .structural]) {
            try await old.ledger.setCategory(payment.id, category: source == .structural ? "own-transfers" : "hobbies", source: source)
        }
        let defaults = PhoneTest.defaults()
        let updated = PhoneBackend(ledger: old.ledger, engine: old.engine, defaults: defaults, engineVersion: { "new-bundle" })
        try await updated.load()
        let keys = try await old.engine.merchantKeys(payments.map { $0.sorting(raw: false) })
        let learned = try await updated.ledger.learned()
        #expect(learned[keys[0]] == "hobbies" && learned[keys[1]] == nil && learned[keys[2]] == nil)
        #expect(defaults.string(forKey: PhoneBackend.learnedVersionKey) == "new-bundle")
    }

    @Test func restoringOlderKeysRebuildsEvenIfThisInstallAlreadySawTheVersion() async throws {
        let source = try await PhoneCountingTests.backend(chosen: ["hobbies"])
        _ = try await source.importFiles([PhoneTest.vrBank([("01.10.2026", "Fictional Shop", "Purchase", -1000)])])
        let id = try #require(try await source.ledger.payments().first?.id)
        try await source.ledger.setCategory(id, category: "hobbies", source: .manual)
        try await source.ledger.remember(["old key": "hobbies"])
        let data = try await source.export().encoded()
        let target = try await PhoneCountingTests.backend()
        try await target.restore(data)
        _ = try await target.importFiles([PhoneTest.vrBank([("20.10.2026", "Fictional Shop", "New purchase", -2000)])])
        #expect(try await target.ledger.payments().last?.categorySource == .learned)
    }

    @Test(arguments: [CategoryFollowUpAnswer.all, .newPayments, .onlySelected],
          [(false, false), (true, false), (false, true), (true, true)])
    func categoryAnswersPreserveTheirRulesAndUndo(answer: CategoryFollowUpAnswer,
                                                  context: (existingRule: Bool, selection: Bool)) async throws {
        let (existingRule, selection) = context
        let phone = try await PhoneCountingTests.backend(chosen: ["groceries", "household", "hobbies"])
        let shops = selection ? ["Fictional Kiosk", "Fictional Workshop"] : ["Fictional Kiosk"]
        let original = shops.flatMap { shop in
            [("01.10.2026", shop, "Selected payment", -1000),
             ("02.10.2026", shop, "Unsorted payment", -2000),
             ("03.10.2026", shop, "Sorted payment", -2500)]
        }
        _ = try await phone.importFiles([PhoneTest.vrBank(original)])
        let paid = try await phone.ledger.payments()
        let selected = Set(paid.filter { $0.amountValue == -10 }.map(\.id))
        let keys = try await phone.engine.merchantKeys(paid.filter { selected.contains($0.id) }.map { $0.sorting(raw: false) })
        for payment in paid where payment.amountValue == -25 || (existingRule && payment.amountValue == -20) {
            try await phone.ledger.setCategory(payment.id, category: "groceries", source: .starter)
        }
        if existingRule {
            // A newer booking was set by hand before this decision and disagrees with the rule.
            _ = try await phone.importFiles([PhoneTest.vrBank([("03.10.2026", shops[0], "Older correction", -3000)])])
            let older = try #require(try await phone.ledger.payments().last)
            try await phone.ledger.setCategory(older.id, category: "household", source: .manual)
            try await phone.ledger.remember(Dictionary(uniqueKeysWithValues: keys.map { ($0, "groceries") }))
        }
        let before = try await phone.ledger.export(on: .distantPast)
        let result = try await phone.switchCategory(ids: selected, to: "Hobbies")
        let followUp = try #require(result.followUp)
        #expect(followUp.count == shops.count * 2)
        #expect(followUp.unsortedCount == (existingRule ? 0 : shops.count))
        #expect(followUp.wording.offersNewPayments)
        if !existingRule {
            #expect(followUp.wording.message(language: .english)?.hasSuffix("those not sorted yet go there with All and “These and new ones”, not with “Only these”.") == true)
            #expect(followUp.wording.message(language: .german)?.hasSuffix("landen mit „Alle“ und „Diese und neue“ dort, mit „Nur diese“ nicht.") == true)
        }
        let pending = try await phone.ledger.export(on: .distantPast)
        #expect(pending.learned == before.learned)
        #expect(pending.payments.filter { selected.contains($0.id) }.allSatisfy { $0.categorySource == .single })
        if answer != .onlySelected { _ = try await followUp.apply(answer) }

        let after = try await phone.ledger.export(on: .distantPast)
        let taught = answer != .onlySelected
        #expect(after.payments.filter { selected.contains($0.id) }.allSatisfy {
            $0.category == "hobbies" && $0.categorySource == (taught ? .manual : .single)
        })
        #expect(after.payments.filter { $0.amountValue == -20 }.allSatisfy {
            $0.category == (answer == .all || (!existingRule && taught) ? "hobbies" : existingRule ? "groceries" : nil)
        })
        #expect(after.payments.filter { $0.amountValue == -25 }.allSatisfy {
            $0.category == (answer == .all ? "hobbies" : "groceries")
        })
        let future: String? = taught ? "hobbies" : existingRule ? "groceries" : nil
        let restored = try await PhoneCountingTests.backend()
        try await restored.restore(after.encoded())
        #expect(try await restored.ledger.payments() == after.payments)
        let restoredRules = try await restored.ledger.learned()
        #expect(keys.allSatisfy { restoredRules[$0] == future })
        _ = try await restored.importFiles([PhoneTest.vrBank(shops.map { ("04.10.2026", $0, "Later purchase", -4000) })])
        let later = try await restored.ledger.payments().filter { $0.amountValue == -40 }
        #expect(later.count == shops.count && later.allSatisfy { $0.category == future })
        let afterImport = try await restored.ledger.payments()
        #expect(afterImport.filter { $0.amountValue != -40 } == after.payments)
        let updated = PhoneBackend(ledger: restored.ledger, engine: restored.engine, defaults: PhoneTest.defaults(),
                                   engineVersion: { "updated" })
        try await updated.load()
        #expect(try await updated.ledger.payments() == afterImport)

        #expect(try await result.undo.perform() == .undone)
        #expect(try await phone.ledger.export(on: .distantPast) == before)
    }

    @Test func endingWithTheQuestionOpenDoesNotTeachAndCategoryRemovalPreservesSingle() async throws {
        let storage = PhoneTest.storage()
        let phone = try await PhoneTest.backend(storage: storage, chosen: ["groceries", "household", "hobbies"])
        _ = try await phone.importFiles([PhoneTest.vrBank([
            ("01.10.2026", "REWE Markt GmbH", "Selected payment", -1000),
            ("02.10.2026", "REWE Markt GmbH", "Other payment", -2000),
        ])])
        let id = try #require(try await phone.ledger.payments().first?.id)
        let question = try await phone.switchCategory(id: id, to: "Hobbies")
        #expect(question.followUp?.count == 1)
        phone.end()
        await phone.ledger.end()
        let ledger = try await Task.detached { try storage.open() }.value
        let reopened = PhoneBackend(ledger: ledger, engine: phone.engine, defaults: PhoneTest.defaults(),
                                    engineVersion: { "updated" })
        try await reopened.load()
        #expect(try await reopened.ledger.learned().isEmpty)
        #expect(try await reopened.ledger.payment(id)?.categorySource == .single)
        try await reopened.unchoose("hobbies", moveTo: "household")
        #expect(try await reopened.ledger.payment(id)?.category == "household")
        #expect(try await reopened.ledger.payment(id)?.categorySource == .single)
        _ = try await reopened.importFiles([PhoneTest.vrBank([("03.10.2026", "REWE Markt GmbH", "Later purchase", -3000)])])
        #expect(try await reopened.ledger.payments().last?.category == "groceries")
    }

    @Test(arguments: [false, true])
    func noAllWhenEveryOtherPaymentIsProtected(conflictingRule: Bool) async throws {
        let phone = try await PhoneCountingTests.backend(chosen: ["household", "groceries", "hobbies"])
        _ = try await phone.importFiles([PhoneTest.vrBank([
            ("01.10.2026", "Fictional Shop", "Selected", -1000),
            ("02.10.2026", "Fictional Shop", "Hand set", -2000),
        ])])
        let paid = try await phone.ledger.payments()
        try await phone.ledger.setCategory(paid[1].id, category: conflictingRule ? "hobbies" : "household", source: .manual)
        let key = try #require(try await phone.engine.merchantKeys([paid[0].sorting(raw: false)]).first)
        if conflictingRule { try await phone.ledger.remember([key: "groceries"]) }
        let answer = try await phone.switchCategory(id: paid[0].id, to: "Hobbies")
        let followUp = try #require(answer.followUp)
        #expect(followUp.count == 0)
        #expect(followUp.wording.question() == "Also new payments from Fictional Shop?")
        try await followUp.apply(.newPayments)
        #expect(try await phone.ledger.learned()[key] == "hobbies")
        #expect(try await phone.ledger.payment(paid[0].id)?.categorySource == .manual)
        #expect(try await phone.ledger.payment(paid[1].id)?.category == (conflictingRule ? "hobbies" : "household"))
    }

    @Test func allIsTheOnlyLearningChoiceWhenEveryOtherPaymentIsUnsorted() async throws {
        let phone = try await PhoneCountingTests.backend(chosen: ["hobbies"])
        _ = try await phone.importFiles([PhoneTest.vrBank([
            ("01.10.2026", "Fictional Kiosk", "Selected payment", -1000),
            ("02.10.2026", "Fictional Kiosk", "Unsorted payment", -2000),
        ])])
        let first = try #require(try await phone.ledger.payments().first)
        let result = try await phone.switchCategory(id: first.id, to: "Hobbies")
        let followUp = try #require(result.followUp)
        #expect(followUp.wording.allTitle() == "All 2")
        #expect(!followUp.wording.offersNewPayments)
        #expect(followUp.wording.message()?.contains("not sorted") == false)
        try await followUp.apply()
        #expect(try await phone.ledger.payments().allSatisfy { $0.category == "hobbies" })
    }

    @Test(arguments: [false, true])
    func aKeyWithoutAShopIdentityStillAsksAndTeaches(selection: Bool) async throws {
        let phone = try await PhoneCountingTests.backend(chosen: ["groceries", "hobbies"])
        let shops = selection ? ["?", "SAS", "Fictional Kiosk"] : ["?"]
        _ = try await phone.importFiles([PhoneTest.vrBank(shops.map { ("01.10.2026", $0, "Fictional purchase", -1000) })])
        let rows = try await phone.ledger.payments()
        try await phone.ledger.remember(["?": "groceries"])
        let result = try await phone.switchCategory(ids: Set(rows.map(\.id)), to: "Hobbies")
        let followUp = try #require(result.followUp)
        #expect(followUp.count == 0 && followUp.shopCount == shops.count)
        #expect(try await phone.ledger.learned() == ["?": "groceries"])
        _ = try await followUp.apply(.newPayments)
        let rules = try await phone.ledger.learned()
        #expect(rules.count == shops.count && rules.values.allSatisfy { $0 == "hobbies" })
        #expect(rules["?"] == "hobbies")
    }

    @Test(arguments: [false, true])
    func aFailedRebuildLeavesTheVersionDueAndRunsAgainAtLaunch(restoring: Bool) async throws {
        let defaults = PhoneTest.defaults()
        let url = try #require(AresiumEngine.bundledScriptURL())
        let source = try String(contentsOf: url, encoding: .utf8) + """
        ;(() => {
            const original = globalThis.AresiumEngine;
            let fail = true;
            globalThis.AresiumEngine = {
                ...original,
                merchantKey(payment) {
                    if (fail) { fail = false; throw new Error("Fictional rebuild failure"); }
                    return original.merchantKey(payment);
                }
            };
        })();
        """
        let engine = try AresiumEngine(script: source)
        let original = try await PhoneCountingTests.backend(chosen: ["hobbies"])
        _ = try await original.importFiles([PhoneTest.vrBank([("01.10.2026", "Fictional Shop", "Purchase", -1000)])])
        let id = try #require(try await original.ledger.payments().first?.id)
        try await original.ledger.setCategory(id, category: "hobbies", source: .manual)
        let target: PhoneBackend
        if restoring {
            target = try await PhoneCountingTests.backend(engine: engine, defaults: defaults)
            #expect(defaults.string(forKey: PhoneBackend.learnedVersionKey) == "counting-test")
            try await target.restore(original.export().encoded())
        } else {
            target = PhoneBackend(ledger: original.ledger, engine: engine, defaults: defaults,
                                  engineVersion: { "counting-test" })
            try await target.load()
        }
        #expect(target.summary.payments == 1)
        #expect(try await target.ledger.payment(id)?.category == "hobbies")
        #expect(defaults.string(forKey: PhoneBackend.learnedVersionKey) == nil)
        #expect(defaults.object(forKey: PhoneBackend.sortingRevisionKey) == nil)
        #expect(try await target.ledger.learned().isEmpty)
        let reopened = PhoneBackend(ledger: target.ledger, engine: engine, defaults: defaults,
                                    engineVersion: { "counting-test" })
        try await reopened.load()
        #expect(try await reopened.ledger.learned() == ["fictional shop": "hobbies"])
        #expect(defaults.string(forKey: PhoneBackend.learnedVersionKey) == "counting-test")
    }

    @Test func anUnreadableEngineVersionStillLoadsTheStoredPayments() async throws {
        let source = try await PhoneCountingTests.backend()
        _ = try await source.importFiles([PhoneTest.vrBank([("01.10.2026", "Fictional Kiosk", "Purchase", -1000)])])
        let defaults = PhoneTest.defaults()
        let launch = PhoneBackend(ledger: source.ledger, engine: source.engine, defaults: defaults,
                                  engineVersion: { throw CocoaError(.fileReadNoPermission) })
        try await launch.load()
        #expect(launch.summary == source.summary)
        #expect(defaults.object(forKey: PhoneBackend.learnedVersionKey) == nil)
        #expect(defaults.object(forKey: PhoneBackend.sortingRevisionKey) == nil)
    }

    @Test(arguments: Array(1...8))
    func olderExportsKeepSavedRules(schema: Int) async throws {
        let phone = try await PhoneCountingTests.backend(chosen: ["groceries", "hobbies"])
        _ = try await phone.importFiles([PhoneTest.vrBank([("01.10.2026", "Fictional Shop", "Purchase", -1000)])])
        var export = try await phone.export().beforeImportHistory(schema: schema)
        export.payments[0].category = "hobbies"
        export.payments[0].categorySource = .manual
        let key = try #require(try await phone.engine.merchantKeys([export.payments[0].sorting(raw: false)]).first)
        export.learned = [LearnedRule(merchant: key, category: "groceries")]
        let restored = try await PhoneCountingTests.backend()
        try await restored.restore(export.encoded())
        #expect(try await restored.ledger.learned() == [key: "groceries"])
        #expect(try await restored.ledger.payments().first?.categorySource == .manual)
    }
}
