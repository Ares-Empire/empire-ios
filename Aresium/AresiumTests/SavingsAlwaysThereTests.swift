import Foundation
import SwiftData
import Testing
@testable import Aresium

/// Brief 387, part 1: Savings & investing is always there, as Own transfers is, because a fund purchase left in Not
/// sorted counts as spending. The list has it once without storing it, the sort after the update moves what waited, and
/// moving into Savings & investing automatically preserves links of money paid back. Made-up payments only.
@MainActor
@Suite(.serialized)
struct SavingsAlwaysThereTests {
    private let savings = CategoryCatalog.savings

    /// Six made-up months: a salary, a supermarket and a fund purchase in each.
    private static let months = PhoneTest.vrBank((1...6).flatMap { month -> [(String, String, String, Int)] in
        let month = String(format: "%02d", month + 4)
        return [("01.\(month).2026", "Fiktiv Werke GmbH", "Gehalt", 240_000),
                ("04.\(month).2026", "REWE Markt GmbH", "REWE SAGT DANKE", -8_000),
                ("10.\(month).2026", "Trade Republic Bank GmbH", "Sparplan Weltfonds", -15_000)]
    })

    /// A phone as an update finds it: `pending` are payments the version before left in Not sorted, since the person had
    /// unticked Savings & investing; the engine's version is the one already seen, the app's own sorting is not.
    private func update(_ phone: PhoneBackend, defaults: UserDefaults, pending: [String]) async throws -> PhoneBackend {
        for id in pending { try await phone.ledger.setCategory(id, category: nil, source: .none) }
        defaults.removeObject(forKey: PhoneBackend.sortingRevisionKey)
        let updated = PhoneBackend(ledger: phone.ledger, engine: phone.engine, defaults: defaults,
                                   engineVersion: { "counting-test" })
        updated.today = { "2026-10-30" }
        return updated
    }

    // MARK: the list

    @Test func itIsInTheListOnceWithoutBeingAChoice() async throws {
        let phone = try await PhoneCountingTests.backend()
        #expect(try await phone.categories().sortingIDs == [savings, CategoryCatalog.ownTransfers])
        #expect(phone.summary.chosen.isEmpty && !phone.hasChosenCategories && phone.waitsForCategories)
        try await phone.choose("groceries")
        #expect(try await phone.categories().sortingIDs == ["groceries", savings, CategoryCatalog.ownTransfers])
        // An entry somebody has stays where it is, and counts as no choice of its own.
        let chosen = [ChosenCategory(id: savings, name: "Depot", order: 0), ChosenCategory(id: "rent", order: 1)]
        let list = PhoneCategoryList(catalog: try #require(phone.catalog), chosen: chosen)
        #expect(list.sortingIDs == [savings, "rent", CategoryCatalog.ownTransfers] && list.name(of: savings) == "Depot")
        #expect(ChosenCategory.ticked(chosen) == 1 && ChosenCategory.ticked([chosen[0]]) == 0)
        // The dashboard offers it both ways and counts it neither as spending nor as income.
        let source = try #require(list.sourceCategories.first { $0.name == "Depot" })
        #expect(source.excludeFromTotals && source.side == nil)
    }

    @Test func itsTickStaysAndItCanBeRenamedWithoutChoosingAnything() async throws {
        let phone = try await PhoneCountingTests.backend()
        let picker = CategoryPickerModel(phone: phone, settle: .seconds(60), changed: {})
        await picker.load()
        func row() -> CategoryGroup.Item? { picker.groups.flatMap(\.items).first { $0.id == savings } }
        #expect(row()?.chosen == true && row()?.isAlwaysThere == true && picker.chosenCount == 0)
        await picker.toggle(savings)
        await picker.askToRemove(savings)
        #expect(row()?.chosen == true && picker.untick == nil && picker.removal == nil)
        #expect(try await phone.ledger.chosen().isEmpty, "a tap stores nothing")
        await #expect(throws: LedgerError.notFound) { try await phone.unchoose(savings, moveTo: nil) }

        picker.beginRename(savings)
        #expect(picker.renameName == "Savings & investing")
        picker.renameName = "Made-up depot"
        await picker.rename()
        #expect(picker.problem == nil && row()?.name == "Made-up depot" && row()?.originalName == "Savings & investing")
        #expect(try await phone.ledger.chosen().map(\.id) == [savings])
        #expect(picker.chosenCount == 0 && !phone.hasChosenCategories && phone.waitsForCategories,
                "a name is no choice: the first run still asks for categories")
        await picker.useOriginalName(savings)
        #expect(row()?.name == "Savings & investing" && row()?.originalName == nil)
        #expect(await picker.flush())
        // Its name typed anywhere finds it; nothing is ticked or made for it.
        let fresh = try await PhoneCountingTests.backend()
        #expect(try await fresh.useCategory(named: "Sparen & Anlegen", side: .spend)
                == CategoryUse(id: savings, outcome: .existing, alsoOffered: nil))
        #expect(try await fresh.ledger.chosen().isEmpty)
    }

    @Test func doneStillAsksWhenOnlyItHasPayments() async throws {
        let phone = try await PhoneCountingTests.backend()
        _ = try await phone.importFiles([Self.months])
        #expect(phone.summary.unsorted == 12, "the fund purchases are sorted before anything is chosen")
        let picker = CategoryPickerModel(phone: phone, settle: .seconds(60), changed: {})
        await picker.load()
        #expect(picker.count(of: savings) == 6 && Set(picker.fitting) == ["groceries", "salary"])
        #expect(!(await picker.closes()) && picker.fittingAsked == 2)
    }

    // MARK: as an extra category

    @Test func itIsNoExtraCategoryButOneFromBeforeStaysUntilTakenOff() async throws {
        let phone = try await PhoneCountingTests.backend(chosen: ["groceries", "salary", "household"])
        _ = try await phone.importFiles([Self.months])
        let shops = try await phone.ledger.payments().filter { $0.category == "groceries" }
        let old = shops[0].id, other = shops[1].id
        try await phone.ledger.setCategory(old, category: "groceries", extras: [savings], source: .manual)
        let store = DashboardStore(phone: phone)
        await store.reload()
        func window(_ id: String) async throws -> TransactionDetailStore {
            let row = try #require(store.dashboard?.transactions.first { $0.id == id })
            let window = store.transactionDetailStore(for: row)
            await window.load()
            window.beginRecategorisation(mode: .add)
            return window
        }
        let plain = try await window(other)
        #expect(!plain.choices.contains { $0.name == "Savings & investing" || $0.name == "Own transfers" })
        plain.mode = .switchCategory
        #expect(plain.choices.contains { $0.name == "Savings & investing" })
        #expect(!store.offeredCategories(for: [other], mode: .add).contains { $0.name == "Savings & investing" })
        #expect(store.offeredCategories(for: [other]).contains { $0.name == "Savings & investing" })
        for names in [["Savings & investing"], ["Household", "Savings & investing"], ["Own transfers"]] {
            await #expect(throws: LedgerError.notFound) { try await phone.saveTags(id: other, categories: names, dropCurrent: false) }
        }
        await #expect(throws: (any Error).self) { try await store.addCategory(ids: [other], name: "Savings & investing") }

        let tagged = try await window(old)
        #expect(tagged.extras == ["Savings & investing"] && tagged.choices.contains { $0.name == "Savings & investing" })
        _ = try await phone.saveTags(id: old, categories: ["Savings & investing", "Household"], dropCurrent: false)
        #expect(try await phone.ledger.payment(old)?.extraCategories == [savings, "household"])
        // Removed from its category: the one added then is the new one, never the one that is always there.
        _ = try await phone.saveTags(id: old, categories: ["Savings & investing", "Household"], dropCurrent: true)
        #expect(try await phone.ledger.payment(old)?.category == "household")
        #expect(try await phone.ledger.payment(old)?.extraCategories == [savings])
        _ = try await phone.saveTags(id: old, categories: [], dropCurrent: false)
        #expect(try await phone.ledger.payment(old)?.extraCategories == [])
    }

    // MARK: the sort after the update

    @Test func theUpdateSortsOnceAndLeavesWhatWasSetByHand() async throws {
        let defaults = PhoneTest.defaults()
        let phone = try await PhoneCountingTests.backend(chosen: ["groceries", "salary", "other"], defaults: defaults)
        _ = try await phone.importFiles([Self.months])
        let funds = try await phone.ledger.payments().filter { $0.place.hasPrefix("Trade") }.map(\.id)
        #expect(funds.count == 6)
        let updated = try await update(phone, defaults: defaults, pending: funds)
        // What somebody moved elsewhere, in each way that keeps it there.
        for (id, source) in zip(funds, [CategorySource.manual, .single, .receipt]) {
            try await phone.ledger.setCategory(id, category: "other", source: source)
        }
        let before = try await updated.dashboard()
        #expect(before.total.expense == 6 * 80 + 6 * 150 && before.total.income == 14_400)
        try await updated.load()
        let after = try await updated.dashboard()
        #expect(after.total.expense == 6 * 80 + 3 * 150 && after.total.income == 14_400)
        #expect(before.byMonth["2026-10"]?.expense == 230 && after.byMonth["2026-10"]?.expense == 80)
        print("TOTALS before \(before.total.expense) after \(after.total.expense)")
        let stored = Dictionary(uniqueKeysWithValues: try await phone.ledger.payments().map { ($0.id, $0) })
        #expect(funds.prefix(3).allSatisfy { stored[$0]?.category == "other" })
        #expect(zip(funds, [CategorySource.manual, .single, .receipt]).allSatisfy { stored[$0]?.categorySource == $1 })
        #expect(funds.dropFirst(3).allSatisfy { stored[$0]?.category == savings && stored[$0]?.categorySource == .starter })
        #expect(try await phone.ledger.chosen().map(\.id) == ["groceries", "salary", "other"], "nothing was ticked")

        // Once: the next launch of the same version sorts nothing again.
        try await phone.ledger.setCategory(funds[5], category: nil, source: .none)
        let again = PhoneBackend(ledger: phone.ledger, engine: phone.engine, defaults: defaults, engineVersion: { "counting-test" })
        try await again.load()
        #expect(try await phone.ledger.payment(funds[5])?.category == nil)
    }

    // MARK: money paid back

    /// A made-up fund purchase and money in from the same bank, linked: the engine makes either a saving.
    private static let linked = PhoneTest.vrBank([
        ("10.10.2026", "Trade Republic Bank GmbH", "Sparplan Weltfonds", -12_000),
        ("12.10.2026", "Scalable Capital GmbH", "Auszahlung", 6_000),
        ("14.10.2026", "Trade Republic Bank GmbH", "Sparplan Weltfonds", -5_000)])

    /// `waiting`: which end the engine would make a saving now; the other one the person set by hand.
    @Test(arguments: [[0], [1], [0, 1]])
    func noAutomaticSortEndsALink(waiting: [Int]) async throws {
        let defaults = PhoneTest.defaults()
        let phone = try await PhoneCountingTests.backend(chosen: ["other", "groceries"], defaults: defaults)
        _ = try await phone.importFiles([Self.linked])
        let payments = try await phone.ledger.payments()
        let ends = [payments[0].id, payments[1].id], alone = payments[2].id
        #expect(payments.allSatisfy { $0.category == savings }, "unlinked, all three are savings")
        let updated = try await update(phone, defaults: defaults, pending: ends + [alone])
        for end in [0, 1] where !waiting.contains(end) {
            try await phone.ledger.setCategory(ends[end], category: "other", source: .single)     // teaches its shop nothing
        }
        _ = try await updated.setPayback(from: ends[1], to: ends[0], amount: 60)
        func holds(_ phone: PhoneBackend, _ step: String) async throws {
            let now = Dictionary(uniqueKeysWithValues: try await phone.ledger.payments().map { ($0.id, $0) })
            #expect(now[ends[1]]?.paysBack == [LedgerPayback(payment: ends[0], amount: "60.00")], "\(step)")
            #expect(waiting.allSatisfy { now[ends[$0]]?.category == nil && now[ends[$0]]?.categorySource == CategorySource.none }, "\(step)")
            #expect(now[alone]?.category == savings, "\(step)")
            #expect(try await phone.dashboard().paybacksIgnored?.isEmpty != false, "\(step)")
        }
        // The update.
        try await updated.load()
        try await holds(updated, "update")
        // A later import, with another payment of the same shop.
        _ = try await updated.importFiles([PhoneTest.vrBank([("20.10.2026", "Trade Republic Bank GmbH", "Sparplan", -5_000)])])
        try await holds(updated, "import")
        // Ticking and unticking sort again too.
        try await updated.choose("drugstore")
        try await updated.unchoose("drugstore", moveTo: nil)
        try await holds(updated, "categories")
        // A restore, also of an export an older version made (then without an entry and with the purchases waiting).
        let restored = try await PhoneCountingTests.backend()
        try await restored.restore(try await updated.export().encoded())
        try await holds(restored, "restore")
        var older = try await updated.export().beforeImportHistory(schema: 9)
        for index in older.payments.indices where older.payments[index].category == savings {
            older.payments[index].category = nil
            older.payments[index].categorySource = .none
        }
        let fromOlder = try await PhoneCountingTests.backend()
        try await fromOlder.restore(older.encoded())
        try await holds(fromOlder, "restore of an older export")
        // The person's own move ends it, as before, and undo brings it back.
        let moved = try await updated.switchCategory(id: ends[waiting[0]], to: "Savings & investing")
        #expect(try await updated.ledger.payment(ends[1])?.paysBack == nil)
        #expect(try await moved.undo?.perform() == .undone)
        try await holds(updated, "undo")
    }

    /// A receipt put in Savings & investing joins a linked payment: the payment keeps its link and stays.
    @Test func aReceiptThatJoinsEndsNoLinkEither() async throws {
        let phone = try await PhoneCountingTests.backend(chosen: ["other"])
        _ = try await phone.importFiles([PhoneTest.vrBank([("10.10.2026", "Fictional Shop", "Purchase", -12_000),
                                                           ("12.10.2026", "Robin Example", "Half", 6_000)])])
        let payments = try await phone.ledger.payments()
        _ = try await phone.setPayback(from: payments[1].id, to: payments[0].id, amount: 60)
        var receipt = CashEntryDraft(direction: .out, amount: 120, date: "2026-10-10", what: "Fictional Shop",
                                     category: savings).receipt(id: "card")
        receipt.kind = .receipt
        receipt.method = .card
        try await phone.ledger.addReceipt(receipt)
        guard case .joined(_, false) = try await phone.ledger.applyReceiptChoice(receipt, paymentID: payments[0].id)
        else { Issue.record("The payment should join without taking the category"); return }
        #expect(try await phone.ledger.payment(payments[0].id)?.category == nil)
        #expect(try await phone.ledger.payment(payments[1].id)?.paysBack?.isEmpty == false)
        // The export holds together with a receipt in a category that has no entry.
        let restored = try await PhoneCountingTests.backend()
        try await restored.restore(try await phone.export().encoded())
        #expect(try await restored.ledger.receipts().first?.category == savings)
    }

    // MARK: export and restore

    private struct SortFailed: Error {}

    @Test(arguments: [false, true])
    func aFailedLaunchLeavesOnlyThePendingSortDue(engineChanged: Bool) async throws {
        let defaults = PhoneTest.defaults()
        let source = try await PhoneCountingTests.backend(chosen: ["hobbies"], defaults: defaults)
        _ = try await source.importFiles([PhoneTest.vrBank([
            ("01.10.2026", "Fictional Kiosk", "Paper bag", -1000),
            ("10.10.2026", "Trade Republic Bank GmbH", "Sparplan Weltfonds", -15000),
        ])])
        let payments = try await source.ledger.payments()
        try await source.ledger.setCategory(payments[0].id, category: "hobbies", source: .single)
        try await source.ledger.setCategory(payments[1].id, category: nil, source: .none)
        let stored = try await source.ledger.payments()
        if !engineChanged { defaults.removeObject(forKey: PhoneBackend.sortingRevisionKey) }
        let version = engineChanged ? "new-bundle" : "counting-test"
        let launch = PhoneBackend(ledger: source.ledger, engine: source.engine, defaults: defaults, engineVersion: { version })
        launch.today = source.today
        launch.beforeSort = { throw SortFailed() }

        try await launch.load()
        #expect(try await launch.ledger.payments() == stored)
        #expect(launch.summary.payments == 2 && launch.summary.unsorted == 1)
        let shown = try await launch.dashboard(language: .english)
        #expect(shown.transactions.count == 2 && shown.total.expense == 160)
        #expect(shown.transactions.first { $0.id == stored[0].id }?.categoryName == "Hobbies")
        #expect(defaults.string(forKey: PhoneBackend.learnedVersionKey) == "counting-test")
        #expect(defaults.object(forKey: PhoneBackend.sortingRevisionKey) as? Int ==
                (engineChanged ? PhoneBackend.sortingRevision : nil))

        let relaunched = PhoneBackend(ledger: source.ledger, engine: source.engine, defaults: defaults, engineVersion: { version })
        relaunched.today = source.today
        try await relaunched.load()
        #expect(relaunched.summary.unsorted == 0)
        #expect(try await relaunched.payment(stored[1].id)?.category == savings)
        #expect(try await relaunched.dashboard().total.expense == 10)
        #expect(defaults.string(forKey: PhoneBackend.learnedVersionKey) == version)
        #expect(defaults.integer(forKey: PhoneBackend.sortingRevisionKey) == PhoneBackend.sortingRevision)
    }

    @Test func aRefusedSortWriteLeavesTheStoredCategoryVisible() async throws {
        let storage = PhoneTest.storage()
        defer { try? FileManager.default.removeItem(at: storage.root) }
        let source = try await PhoneTest.backend(storage: storage)
        _ = try await source.importFiles([PhoneTest.vrBank([
            ("10.10.2026", "Trade Republic Bank GmbH", "Sparplan Weltfonds", -15000)
        ])])
        let payment = try #require(try await source.ledger.payments().first)
        try await source.ledger.setCategory(payment.id, category: nil, source: .none)
        let readOnly = try await Task.detached {
            let schema = Schema(versionedSchema: LedgerSchemaCurrent.self)
            let config = ModelConfiguration("Aresium", schema: schema, url: storage.storeURL,
                                            allowsSave: false, cloudKitDatabase: .none)
            let container = try ModelContainer(for: schema, migrationPlan: LedgerMigrationPlan.self,
                                               configurations: config)
            return PhoneLedger(modelContainer: container)
        }.value
        let defaults = PhoneTest.defaults()
        defaults.set("counting-test", forKey: PhoneBackend.learnedVersionKey)
        let launch = PhoneBackend(ledger: readOnly, engine: source.engine, defaults: defaults, engineVersion: { "counting-test" })
        launch.today = source.today
        try await launch.load()
        #expect(launch.summary.payments == 1 && launch.summary.unsorted == 1)
        #expect(try await launch.payment(payment.id)?.category == nil)
        #expect(try await launch.dashboard().total.expense == 150)
        #expect(defaults.object(forKey: PhoneBackend.sortingRevisionKey) == nil)
    }

    @Test func aFailedRestoreAndLaunchLeaveTheSortDue() async throws {
        let source = try await PhoneCountingTests.backend()
        _ = try await source.importFiles([PhoneTest.vrBank([
            ("10.10.2026", "Trade Republic Bank GmbH", "Sparplan Weltfonds", -15000)
        ])])
        var old = try await source.export().beforeImportHistory(schema: 9)
        old.payments[0].category = nil
        old.payments[0].categorySource = .none

        let defaults = PhoneTest.defaults()
        let phone = try await PhoneCountingTests.backend(engine: source.engine, defaults: defaults)
        #expect(defaults.string(forKey: PhoneBackend.learnedVersionKey) == "counting-test")
        #expect(defaults.integer(forKey: PhoneBackend.sortingRevisionKey) == PhoneBackend.sortingRevision)
        phone.beforeSort = { throw SortFailed() }
        try await phone.restore(old.encoded())
        #expect(phone.summary.payments == 1 && phone.summary.unsorted == 1)
        #expect(try await phone.export().beforeImportHistory(schema: 9).payments == old.payments)
        #expect(defaults.object(forKey: PhoneBackend.learnedVersionKey) == nil)
        #expect(defaults.object(forKey: PhoneBackend.sortingRevisionKey) == nil)

        let launch = PhoneBackend(ledger: phone.ledger, engine: phone.engine, defaults: defaults,
                                  engineVersion: { "counting-test" })
        launch.today = { "2026-10-30" }
        launch.beforeSort = { throw SortFailed() }
        try await launch.load()
        #expect(launch.summary == phone.summary)
        #expect(try await launch.export().beforeImportHistory(schema: 9).payments == old.payments)
        #expect(defaults.object(forKey: PhoneBackend.learnedVersionKey) == nil)
        #expect(defaults.object(forKey: PhoneBackend.sortingRevisionKey) == nil)

        let relaunched = PhoneBackend(ledger: phone.ledger, engine: phone.engine, defaults: defaults,
                                      engineVersion: { "counting-test" })
        relaunched.today = launch.today
        try await relaunched.load()
        #expect(try await relaunched.payment(old.payments[0].id)?.category == savings)
        #expect(try await relaunched.dashboard().total.expense == 0)
        #expect(defaults.string(forKey: PhoneBackend.learnedVersionKey) == "counting-test")
        #expect(defaults.integer(forKey: PhoneBackend.sortingRevisionKey) == PhoneBackend.sortingRevision)
    }

    @Test func anExportWithoutAnEntryForItRestores() async throws {
        let phone = try await PhoneCountingTests.backend(chosen: ["groceries", "salary"])
        _ = try await phone.importFiles([Self.months])
        let shop = try #require(try await phone.ledger.payments().first { $0.category == "groceries" })
        try await phone.ledger.setCategory(shop.id, category: "groceries", extras: [savings], source: .manual)
        let file = try await phone.export()
        #expect(file.schema == 11 && !file.categories.contains { $0.id == savings })
        #expect(file.payments.contains { $0.category == savings })
        let restored = try await PhoneCountingTests.backend()
        try await restored.restore(file.encoded())
        #expect(try await restored.ledger.payments() == file.payments)
        #expect(try await restored.export().categories == file.categories)
        // Own transfers stays no extra category, and an unknown one is refused as before.
        for wrong in [CategoryCatalog.ownTransfers, "drugstore"] {
            var bad = file
            bad.payments[0].extraCategories = [wrong]
            #expect(throws: LedgerError.self) { try bad.validate(catalog: try #require(phone.catalog)) }
        }
    }

    @Test func aNewerExportSaysSoInsteadOfCallingTheFileDamaged() async throws {
        let phone = try await PhoneCountingTests.backend()
        var newer = try await phone.export()
        newer.schema = LedgerExport.currentSchema + 1
        #expect(throws: LedgerError.newerExport) { try LedgerExport.decode(newer.encoded()) }
        // Also when this version cannot read the rest of it.
        let unreadable = Data(#"{"app":"Aresium","schema":99,"payments":"another shape"}"#.utf8)
        #expect(throws: LedgerError.newerExport) { try LedgerExport.decode(unreadable) }
        #expect(LedgerError.newerExport.localizedDescription.contains("newer version of Aresium"))
        for other in [#"{"app":"Other","schema":99}"#, #"{"app":"Aresium","schema":10}"#, "no JSON"] {
            do { _ = try LedgerExport.decode(Data(other.utf8)); Issue.record("read \(other)") }
            catch LedgerError.invalidExport { }
            catch { Issue.record("\(error)") }
        }
    }
}
