import Foundation
import Testing
@testable import Aresium

/// Brief 387, part 5: the sorting shows first what Aresium would choose itself, also when that isn't ticked, and the
/// picker offers the categories that fit. Made-up payments; the shops are chains the engine's shop list knows.
@MainActor
@Suite(.serialized)
struct QuickSortSuggestionTests {
    private static let rows = [("05.08.2026", "FRESSNAPF FIKTIVSTADT", "Einkauf", -3_000), ("05.09.2026", "FRESSNAPF FIKTIVSTADT", "Einkauf", -3_100),
                               ("05.10.2026", "FRESSNAPF FIKTIVSTADT", "Einkauf", -3_200),
                               ("06.10.2026", "ROSSMANN FIKTIVSTADT", "Einkauf", -1_900), ("07.10.2026", "ROSSMANN FIKTIVSTADT", "Einkauf", -1_800),
                               ("08.10.2026", "Fiktiva Muster", "Danke", -1_000), ("09.10.2026", "Fiktiva Muster", "Danke nochmal", -1_100)]

    private func setup(chosen: [String] = ["groceries", "salary"], _ rows: [(String, String, String, Int)] = rows)
        async throws -> (PhoneBackend, DashboardStore) {
        let phone = try await PhoneCountingTests.backend(chosen: chosen)
        _ = try await phone.importFiles([PhoneTest.vrBank(rows)])
        let store = DashboardStore(phone: phone)
        await store.reload()
        return (phone, store)
    }

    // MARK: the sorting

    @Test func theFirstTileIsWhatAresiumWouldChoose() async throws {
        let (phone, store) = try await setup()
        let flow = QuickSortFlow(store: store)
        #expect(flow.card?.suggested == nil && !flow.isPrepared, "the tiles wait")
        await flow.prepare()
        #expect(flow.isPrepared)
        let card = try #require(flow.card)
        #expect(card.title.contains("FRESSNAPF") && card.suggested == "Pets")
        #expect(card.choices.first?.name == "Pets" && card.shownChoices.filter { $0.name == "Pets" }.count == 1)
        #expect(card.choices.first?.icon == phone.catalog?.look("pets").icon, "its own look, though it isn't ticked")
        #expect(card.choices.contains { $0.name == "Groceries" } && !phone.summary.chosen.contains { $0.id == "pets" })
        // A person no list knows: no tile more.
        flow.skip(); flow.skip()
        #expect(flow.card?.title == "Fiktiva Muster" && flow.card?.suggested == nil)
        #expect(flow.card?.choices.first?.name != "Pets")
    }

    @Test func oneTapTicksItAndSortsAndUndoTakesBothBack() async throws {
        let (phone, store) = try await setup()
        let before = try await phone.ledger.batchSnapshot()
        let flow = QuickSortFlow(store: store)
        await flow.prepare()
        try await #require(flow.card).sort("Pets")
        #expect(flow.problem == nil && flow.sortedPayments == 3 && flow.position == 1)
        let list = try await phone.categories()
        #expect(list.isChosen("pets") && list.chosen.last?.id == "pets" && phone.summary.chosen.map(\.id) == ["groceries", "salary", "pets"])
        #expect(try await phone.paymentCount(in: "pets") == 3)
        let learned = try await phone.ledger.learned()
        #expect(learned.values.contains("pets"), "and the name is learned")
        #expect(store.dashboard?.categories.contains { $0.name == "Pets" } == true)

        await flow.undo()
        #expect(flow.problem == nil && flow.position == 0 && flow.card?.suggested == "Pets", "the card is back with its suggestion")
        let after = try await phone.ledger.batchSnapshot()
        #expect(after == before, "list, payments and learned names as before")
        #expect(phone.summary.chosen.map(\.id) == ["groceries", "salary"])
        // And again, now kept.
        try await #require(flow.card).sort("Pets")
        #expect(try await phone.paymentCount(in: "pets") == 3)
    }

    /// Ticked but not sorted yet (an earlier card's tap ticked it): the same tile, first and marked, and nothing is ticked twice.
    @Test func aTickedOneIsMovedToTheFront() async throws {
        let (phone, store) = try await setup()
        try await phone.ledger.choose("drugstore")
        try await phone.refresh()
        await store.reloadAfterTransactionChange()
        let flow = QuickSortFlow(store: store)
        await flow.prepare()
        flow.skip()
        let card = try #require(flow.card)
        #expect(card.title.contains("ROSSMANN") && card.suggested == "Drugstore" && card.choices.first?.name == "Drugstore")
        #expect(card.choices.filter { $0.name == "Drugstore" }.count == 1)
        await card.sort("Drugstore")
        let drugstore = try await phone.paymentCount(in: "drugstore")
        #expect(drugstore == 2 && phone.summary.chosen.filter { $0.id == "drugstore" }.count == 1)
        await flow.undo()
        #expect(phone.summary.chosen.contains { $0.id == "drugstore" }, "it was ticked before, so it stays")
    }

    /// Another tile than the suggestion ticks nothing.
    @Test func anotherTileLeavesTheSuggestionUnticked() async throws {
        let (phone, store) = try await setup()
        let flow = QuickSortFlow(store: store)
        await flow.prepare()
        try await #require(flow.card).sort("Groceries")
        #expect(phone.summary.chosen.map(\.id) == ["groceries", "salary"])
        #expect(try await phone.paymentCount(in: "groceries") == 3)
    }

    /// The last change wins: an undo after something else was saved is refused and takes nothing back.
    @Test func aLaterChangeKeepsTheTick() async throws {
        let (phone, store) = try await setup()
        let flow = QuickSortFlow(store: store)
        await flow.prepare()
        try await #require(flow.card).sort("Pets")
        try await phone.choose("rent")
        await flow.undo()
        #expect(flow.problem == "Cannot undo because the data changed.")
        #expect(phone.summary.chosen.map(\.id) == ["groceries", "salary", "pets", "rent"])
        #expect(try await phone.paymentCount(in: "pets") == 3)
    }

    @Test func undoDisablesTilesAndCategoryCreationDisablesUndo() async throws {
        let (phone, store) = try await setup()
        let flow = QuickSortFlow(store: store)
        await flow.prepare()
        try await #require(flow.card).sort("Pets")
        let next = try #require(flow.card)
        #expect(flow.canUndo && flow.canUseTiles)

        let dashboard = TestSuspension()
        phone.beforeWork = { work in if work == .dashboard { try await dashboard.sleep() } }
        next.newCategory.name = "Fictional crafts"
        let creating = Task { await next.createCategory() }
        await dashboard.entered()
        #expect(next.newCategory.isMaking && !flow.canUndo && !flow.canSkip)
        await flow.undo()
        #expect(flow.position == 1)
        dashboard.release()
        _ = await creating.value

        // Creating a category changes the ledger and makes the old undo stale. Sort the next card first.
        phone.beforeWork = nil
        await next.sort("Groceries")
        phone.beforeWork = { work in if work == .dashboard { try await dashboard.sleep() } }
        let undoing = Task { await flow.undo() }
        await dashboard.entered()
        #expect(flow.isUndoing && !flow.canUseTiles && !flow.canUndo && !flow.canSkip)
        dashboard.release()
        await undoing.value
        #expect(flow.position == 1 && flow.canUseTiles)
    }

    @Test func theMostFrequentResultOfTheCardsDirection() async throws {
        let (phone, _) = try await setup()
        let list = try await phone.categories()
        func suggestion(_ fits: [String], side: CategorySide = .spend, of other: PhoneCategoryList? = nil) -> String? {
            let byID = Dictionary(uniqueKeysWithValues: fits.enumerated().map { ("p\($0.offset)", $0.element) })
            return QuickSort.suggestion(for: Set(byID.keys).union(["without"]), side: side, fits: byID.merging(["other": "rent"]) { a, _ in a },
                                        list: other ?? list)
        }
        #expect(suggestion(["pets", "gifts", "pets"]) == "pets")
        #expect(suggestion(["gifts", "pets"]) == "pets", "as many each: the first in the engine's order")
        #expect(suggestion([]) == nil)
        #expect(suggestion(["groceries", "groceries", "salary"], side: .income) == "salary", "money in isn't offered Groceries")
        #expect(suggestion(["groceries"], side: .income) == nil)
        #expect(suggestion([CategoryCatalog.savings], side: .income) == CategoryCatalog.savings)
        #expect(suggestion(["friends"], side: .income) == "friends", "offered both ways from its tick on")
        let offered = PhoneCategoryList(catalog: list.catalog, chosen: [ChosenCategory(id: "groceries", order: 0, otherSide: true)])
        #expect(suggestion(["groceries"], side: .income, of: offered) == "groceries")
    }

    /// A payment with money paid back linked to it is never suggested a transfer category, as in the automatic sorts.
    @Test func aLinkedPaymentIsNotMeantForATransfer() async throws {
        let phone = try await PhoneCountingTests.backend()
        func payment(_ id: String, _ who: String, _ amount: String, paysBack: [LedgerPayback]? = nil) -> LedgerPayment {
            LedgerPayment(id: id, account: "fictional", source: "bank", externalId: id, bookingDate: "2026-10-05", amount: amount,
                          currency: "EUR", text: "Sparplan", counterparty: who, category: nil, categorySource: .none,
                          extraCategories: [], sequence: Int(id.filter(\.isNumber)) ?? 0, paysBack: paysBack)
        }
        try await phone.ledger.restore(LedgerExport(schema: 10, exported: "2026-10-30",
            accounts: [LedgerAccount(id: "fictional", name: "Fictional bank")],
            payments: [payment("p1", "Trade Republic Bank GmbH", "-50.00"), payment("p2", "Trade Republic Bank GmbH", "-50.00"),
                       payment("p3", "Erika Beispiel", "20.00", paysBack: [LedgerPayback(payment: "p2", amount: "20.00")])],
            categories: [ChosenCategory(id: "groceries", order: 0)], learned: [], layouts: [], receipts: [], nameRules: []),
            catalog: #require(phone.catalog))
        let suggestions = try await phone.sortingSuggestions()
        #expect(suggestions.fits["p1"] == CategoryCatalog.savings)
        #expect(suggestions.linked == ["p2", "p3"])
        let store = DashboardStore(phone: phone)
        await store.reload()
        let flow = QuickSortFlow(store: store)
        await flow.prepare()
        let card = try #require(flow.card)
        #expect(card.ids == ["p1", "p2"])
        #expect(card.suggested == nil)
        #expect(card.choices.contains { $0.name == "Savings & investing" }, "a deliberate Switch is still offered")
    }

    @Test func suggestionsThatTakeTooLongStartWithTheNextCard() async throws {
        let (_, store) = try await setup()
        let flow = QuickSortFlow(store: store)
        await flow.prepare(patience: .zero)
        #expect(flow.isPrepared)
        flow.skip()
        #expect(flow.card?.suggested == "Drugstore")
        #expect(QuickSortFlow(store: DashboardStore()).card == nil)
    }

    // MARK: the picker

    @Test func useTheOnesThatFitAlsoWhenOthersAreTicked() async throws {
        let (phone, _) = try await setup()
        let picker = CategoryPickerModel(phone: phone, sleep: { _ in try await Task.sleep(for: .seconds(3_600)) }) {}
        await picker.load()
        #expect(picker.chosenCount == 2 && Set(picker.fitting) == ["pets", "drugstore"] && !picker.asksOnDone)
        #expect(ChooseCategoriesWording.useFitting(15, language: .english) == "Use the 15 that fit")
        #expect(ChooseCategoriesWording.useFitting(15, language: .german) == "Die 15 passenden verwenden")
        #expect(ChooseCategoriesWording.useFitting(1, language: .english) == "Use the one that fits")
        #expect(ChooseCategoriesWording.useFitting(1, language: .german) == "Die eine passende verwenden")
        // One ticked by hand: one less. Then the button ticks the rest, and Done closes without asking.
        await picker.toggle("pets")
        #expect(picker.fitting == ["drugstore"])
        await picker.tickFitting()
        #expect(picker.fitting.isEmpty && picker.chosenCount == 4)
        #expect(await picker.closes() && !picker.asksToUseFitting)
        let pets = try await phone.paymentCount(in: "pets"), drugstore = try await phone.paymentCount(in: "drugstore")
        #expect(pets == 3 && drugstore == 2)
        #expect(phone.summary.unsorted == 2 && picker.fitting.isEmpty)
    }

    /// Nothing ticked: the button is there too, and Done still asks.
    @Test func withNothingTickedDoneStillAsks() async throws {
        let (phone, _) = try await setup(chosen: [])
        let picker = CategoryPickerModel(phone: phone) {}
        await picker.load()
        #expect(picker.fitting.count == 2 && picker.asksOnDone)
        #expect(!(await picker.closes()) && picker.asksToUseFitting && picker.fittingAsked == 2)
    }
}
