import Foundation
import Testing
@testable import Aresium

/// Brief 387, part 4: the search field in Settings → Categories and in the window that changes a category. Made-up names.
@MainActor
@Suite(.serialized)
struct CategorySearchTests {
    /// Enough categories for the window's field: twelve for spending, with Savings & investing and Own transfers besides.
    private static let chosen = ["groceries", "eating-out", "rent", "utilities", "bus-train", "car-fuel", "health", "clothes",
                                 "sports-fitness", "subscriptions", "insurance", "travel", "salary"]

    private func phone(_ chosen: [String] = chosen) async throws -> PhoneBackend {
        let phone = try await PhoneTest.backend(chosen: chosen)
        _ = try await phone.importFiles([PhoneTest.vrBank([("05.10.2026", "REWE Markt GmbH", "REWE SAGT DANKE", -2345),
                                                           ("08.10.2026", "Fiktiv Boulderhalle", "Eintritt", -1400),
                                                           ("01.10.2026", "Fictional Employer GmbH", "Gehalt Oktober", 210000)])])
        return phone
    }

    private func window(_ phone: PhoneBackend, mode: RecategorisationMode = .switchCategory) async throws -> TransactionDetailStore {
        let dashboard = DashboardStore(phone: phone)
        await dashboard.reload()
        let row = try #require(dashboard.dashboard?.transactions.first { $0.place.contains("REWE") })
        let store = dashboard.transactionDetailStore(for: row)
        await store.load()
        store.beginRecategorisation(mode: mode)
        return store
    }

    // MARK: how a name is found

    @Test func theShownNameAndTheOriginalInBothLanguages() async throws {
        let catalog = try #require(try await phone(["rent"]).catalog)
        func finds(_ query: String, shown: String, id: String?) -> Bool {
            CategorySearch.matches(query, shown: shown, id: id, catalog: catalog)
        }
        #expect(finds("rent", shown: "Rent", id: "rent") && finds("Miete", shown: "Rent", id: "rent"))
        #expect(finds("mie", shown: "Rent", id: "rent") && finds("Mite", shown: "Rent", id: "rent"), "a letter may be missing")
        #expect(finds("flat", shown: "Our flat", id: "rent") && finds("rent", shown: "Our flat", id: "rent"), "renamed")
        #expect(finds("rent", shown: "Miete", id: "rent"), "the German app")
        #expect(finds("caf", shown: "Café Fiktiv", id: "custom-x") && !finds("rent", shown: "Café Fiktiv", id: "custom-x"))
        // The name on the screen matches anywhere, the others only from the start of a word.
        #expect(finds("ilities", shown: "Utilities", id: "utilities"))
        let fees = try #require(catalog.defaults.first { $0.name.de == "Gebühren" })
        #expect(!finds("ren", shown: "Fees", id: fees.id) && finds("gebü", shown: "Fees", id: fees.id)
                && finds("Gebuhren", shown: "Fees", id: fees.id))
        #expect(CategorySearch.prompt(language: .english) == "Search categories"
                && CategorySearch.prompt(language: .german) == "Kategorien suchen")
        #expect(CategorySearch.noMatch(" Aquarium ", language: .german) == "Keine Kategorie für „Aquarium“ gefunden.")
    }

    // MARK: the change window

    @Test func theWindowHasTheFieldFromTwelveCategoriesOn() async throws {
        let many = try await window(phone())
        #expect(many.choices.count >= 12 && many.offersSearch)
        let few = try await window(phone(["groceries", "rent", "salary"]))
        #expect(few.choices.count < 12 && !few.offersSearch)
        few.picks.search("rent")
        #expect(few.shownChoices.map(\.name) == few.choices.map(\.name) && few.searched.isEmpty && !few.findsNothing)
    }

    @Test func itShowsWhatItFindsAndKeepsThePickedOne() async throws {
        let store = try await window(phone())
        #expect(store.shownChoices.map(\.name) == store.choices.map(\.name) && !store.findsNothing)
        store.picks.search("  miete ")
        #expect(store.shownChoices.map(\.name) == ["Rent"] && !store.findsNothing)
        store.select("Rent")
        store.picks.search("cloth")
        #expect(Set(store.shownChoices.map(\.name)) == ["Rent", "Clothes"])
        store.picks.search("Aquarium")
        #expect(store.shownChoices.map(\.name) == ["Rent"] && store.findsNothing, "the picked one is no find")
        store.picks.search("")
        #expect(store.shownChoices.count == store.choices.count && store.isPicked("Rent"))
        // A new opening starts without the last search; every extra picked stays in view in Add.
        store.picks.search("rent")
        store.beginRecategorisation(mode: .add)
        #expect(store.picks.query.isEmpty)
        store.select("Rent"); store.select("Clothes")
        store.picks.search("travel")
        #expect(Set(store.shownChoices.map(\.name)) == ["Rent", "Clothes", "Travel"])
    }

    @Test func newCategoryTakesOverWhatWasTyped() async throws {
        let phone = try await phone()
        let store = try await window(phone)
        store.picks.search(" Aquarium ")
        store.beginNewCategory()
        #expect(store.newCategory.isAsking && store.newCategory.name == "Aquarium" && store.newCategory.canCreate)
        store.newCategory.isAsking = false
        await store.createCategory()
        #expect(store.isPicked("Aquarium") && store.shownChoices.map(\.name) == ["Aquarium"] && !store.findsNothing)
        // A name that can't be taken says so; the next text leaves that behind.
        store.picks.search("Bargeld")
        store.beginNewCategory()
        await store.createCategory()
        #expect(store.newCategory.problem != nil && store.newCategory.name == "Bargeld")
        store.picks.search("Bargeld x")
        #expect(store.newCategory.problem == nil)
        store.beginNewCategory()
        #expect(store.newCategory.name == "Bargeld x")
        // Nothing typed: the field is empty.
        store.newCategory.cancel()
        store.picks.search("")
        store.beginNewCategory()
        #expect(store.newCategory.name.isEmpty)
    }

    /// A built-in one that isn't ticked is in no tile: its name, typed in either language, brings it back.
    @Test func theTypedTextStandsInTheLanguagesQuotationMarks() {
        #expect(CategorySearch.quoted("Beekeeping", language: .english) == "“Beekeeping”")
        #expect(CategorySearch.quoted("Bienenzucht", language: .german) == "„Bienenzucht“")
    }

    @Test func typingABuiltInNameBringsItBack() async throws {
        let phone = try await phone(Self.chosen.filter { $0 != "rent" } + ["gifts"])
        let store = try await window(phone)
        store.picks.search("Miete")
        #expect(store.offersSearch && store.findsNothing)
        store.beginNewCategory()
        await store.createCategory()
        #expect(store.isPicked("Rent") && store.shownChoices.map(\.name) == ["Rent"])
        let list = try await phone.categories()
        #expect(list.isChosen("rent") && list.custom.isEmpty)
    }

    // MARK: Settings → Categories

    private func picker(_ phone: PhoneBackend) async -> CategoryPickerModel {
        let model = CategoryPickerModel(phone: phone, sleep: { _ in try await Task.sleep(for: .seconds(3_600)) }) {}
        await model.load()
        return model
    }

    @Test func settingsFindsTickedAndUntickedOnes() async throws {
        let phone = try await phone(["groceries", "rent"])
        try await phone.rename("rent", to: "Our flat")
        let model = await picker(phone)
        #expect(model.shownGroups == model.groups)
        model.search("rent")
        #expect(model.shownGroups.flatMap(\.items).map(\.id) == ["rent", "parents-family"], "also inside a shown name")
        for query in ["MIETE", "our fl"] {
            model.search(query)
            #expect(model.shownGroups.flatMap(\.items).map(\.id) == ["rent"], "\(query)")
            #expect(model.shownGroups.map(\.title) == ["Home"] && model.newName.isEmpty && !model.findsNothing)
        }
        model.search("cloth")
        #expect(model.shownGroups.flatMap(\.items).map(\.id) == ["clothes"])
        await model.toggle("clothes")
        #expect(model.shownGroups.flatMap(\.items).map(\.chosen) == [true], "ticked where it was found")
        model.search("  ")
        #expect(model.searched.isEmpty && model.shownGroups == model.groups)
    }

    @Test func settingsAddsWhatItDidNotFind() async throws {
        let phone = try await phone(["groceries"])
        let model = await picker(phone)
        model.search("Aquar")
        #expect(model.findsNothing && model.newName == "Aquar")
        model.search("Aquarium")
        #expect(model.newName == "Aquarium")
        model.search("rent")
        #expect(model.newName.isEmpty && !model.findsNothing, "a find takes the text back")
        model.search("Aquarium")
        await model.addCustom()
        #expect(model.shownCustom.map(\.name) == ["Aquarium"] && model.shownGroups.isEmpty && !model.findsNothing)
        #expect(model.newName.isEmpty && model.problem == nil)
        model.search("Aquarium x")
        model.search("")
        #expect(model.newName.isEmpty && model.custom.count == 1)
        // What was typed in the row itself stays.
        model.newName = "Terrarium"
        model.search("rent")
        model.search("")
        #expect(model.newName == "Terrarium")
    }
}
