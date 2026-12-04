import Foundation
import Testing
@testable import Aresium

/// The phone: imports with and without a known layout, sorting into the chosen categories, corrections that
/// teach, categories ticked and unticked, the dashboard and the widget, all on the phone.
@MainActor
struct PhoneBackendTests {

    // MARK: imports

    @Test func importSortsNewPaymentsAndCountsThem() async throws {
        let phone = try await PhoneTest.backend(chosen: ["groceries", "rent"])
        let file = PhoneTest.vrBank([
            ("01.10.2026", "REWE Markt GmbH", "REWE SAGT DANKE", -2345),
            ("02.10.2026", "Fiktiv Hausverwaltung", "Miete Oktober", -78000),
            ("03.10.2026", "Fiktiv Laden", "Einkauf", -500),
        ])
        let results = try await phone.importFiles([file])
        #expect(results == [PhoneImportResult(name: "vr.csv", added: 3, already: 0, sorted: 2, waiting: 1,
                                               account: results.first?.account, accountID: results.first?.accountID,
                                               newIDs: results.first?.newIDs ?? [])])
        // The stored account's id, which Aresium's messages use to know the account was imported (brief 45).
        #expect(results.first?.accountID == (try await phone.ledger.payments().first?.account))
        #expect(Set(results.first?.newIDs ?? []) == Set(try await phone.ledger.payments().map(\.id)))
        #expect(ImportWording.summary(results)
                == "3 new · 0 already there · 2 sorted · 1 not sorted")
        #expect(results.first?.displayMessage == "vr.csv: 3 new · 0 already there")
        let payments = try await phone.ledger.payments()
        #expect(payments.map(\.category) == ["groceries", "rent", nil])
        #expect(payments.map(\.categorySource) == [.starter, .starter, .none])
        #expect(phone.summary.unsorted == 1)
    }

    @Test func anUnknownLayoutWaitsForTheConfirmedOne() async throws {
        let phone = try await PhoneTest.backend(chosen: ["groceries"])
        let file = try PhoneTest.fixture("unknown-fiktivbank.csv")
        let first = try await phone.importFiles([file])
        let guess = try #require(first.first?.layoutGuess)
        #expect(!(first.first?.failed ?? true) && phone.summary.payments == 0)
        #expect(first.first?.displayMessage == "unknown-fiktivbank.csv: check its columns")

        // Confirmed as guessed: saved, then the file reads with it.
        let layout = try #require(LayoutDraft(guess: guess).layout)
        try await phone.saveLayout(layout)
        let second = try await phone.importFiles([file])
        #expect(second.first?.layoutGuess == nil && second.first?.added == 4 && phone.summary.payments == 4)
        let payments = try await phone.ledger.payments()
        #expect(Set(payments.map(\.amount)) == ["-23.17", "-3.20", "1181.60"])
        // The next file of that bank needs no question, and its payments are already there.
        let third = try await phone.importFiles([file])
        #expect(third.first?.layoutGuess == nil && third.first?.added == 0 && third.first?.already == 4)
    }

    @Test func importStoreAsksForTheLayoutThenImports() async throws {
        let phone = try await PhoneTest.backend(chosen: ["groceries"])
        let dashboard = DashboardStore(phone: phone)
        let imports = ImportStore(dashboard: dashboard, background: PhoneActivity(), bannerScheduler: ImportTestTimer().schedule)
        let directory = PhoneTest.storage().root
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appending(path: "Fiktivbank.csv")
        try PhoneTest.fixture("unknown-fiktivbank.csv").data.write(to: url)

        await imports.receive([url])
        await imports.importAndWait()
        let request = try #require(imports.layoutRequest)
        #expect(request.file.name == "Fiktivbank.csv" && phone.summary.payments == 0)

        let model = ColumnCheckModel(request: request, phone: phone, imports: imports)
        #expect(model.canConfirm)
        #expect(await model.confirm())
        #expect(imports.layoutRequest == nil)
        await imports.importAndWait()
        #expect(phone.summary.payments == 4)
        // How many the shop rules sort depends on the engine's shop list; the counts add up either way.
        let line = try #require(imports.banner?.message)
        #expect(line.hasPrefix("4 new · 0 already there · ") && line.hasSuffix(" not sorted"))
        #expect(dashboard.dashboard?.transactions.count == 4)
    }

    @Test func aLanguageChangeRebuildsTheDashboardAndWordsTheSameImportAgain() async throws {
        let phone = try await PhoneTest.backend(chosen: ["groceries"])
        let dashboard = DashboardStore(phone: phone)
        let imports = ImportStore(dashboard: dashboard, background: PhoneActivity(), bannerScheduler: ImportTestTimer().schedule)
        let file = PhoneTest.vrBank([("01.10.2026", "Fictional Kiosk", "Paper bag", -250)], name: "Fictional.csv")
        imports.debugImport([file])
        await imports.importAndWait()
        let bannerID = try #require(imports.banner?.id)
        let ids = try await phone.ledger.payments().map(\.id)
        let total = dashboard.dashboard?.total.expense

        for language in [AppLanguage.english, .german, .english] {
            try await AppLanguage.$scoped.withValue(language) {
                await dashboard.reloadAfterTransactionChange()
                let category = try #require(try await phone.categories().name(of: "groceries"))
                #expect(dashboard.dashboard?.pick.spend.contains(category) == true)
                #expect(category == (language == .german ? "Lebensmittel" : "Groceries"))
                #expect(imports.banner?.id == bannerID)
                #expect(imports.banner?.message.hasPrefix(language == .german ? "1 neu · 0 schon da" : "1 new · 0 already there") == true)
                #expect(imports.banner?.files == [language == .german ? "Fictional.csv: 1 neu · 0 schon da" : "Fictional.csv: 1 new · 0 already there"])
                #expect(try await phone.ledger.payments().map(\.id) == ids)
                #expect(dashboard.dashboard?.total.expense == total)
            }
        }

        imports.debugImport([PhoneTest.vrBank([("02.10.2026", "Fictional Cafe", "Cup", -300)])])
        await imports.importAndWait()
        #expect(phone.summary.payments == 2 && imports.banner?.results.first?.added == 1)
    }

    @Test func aSkippedLayoutImportsNothing() async throws {
        let phone = try await PhoneTest.backend(chosen: ["groceries"])
        let imports = ImportStore(dashboard: DashboardStore(phone: phone), background: PhoneActivity(), bannerScheduler: ImportTestTimer().schedule)
        imports.debugImport([try PhoneTest.fixture("unknown-fiktivbank.csv")])
        await imports.importAndWait()
        let request = try #require(imports.layoutRequest)
        ColumnCheckModel(request: request, phone: phone, imports: imports).cancel()
        #expect(imports.layoutRequest == nil && imports.waitingCount == 0)
        #expect(phone.summary.payments == 0 && phone.summary.layouts == 0)
    }

    @Test func zipAndBrokenFilesAreWordedAndKeptForRetry() async throws {
        let phone = try await PhoneTest.backend(chosen: ["groceries"])
        let zip = ImportFile(name: "Sparkasse.zip", data: Data([0x50, 0x4B, 0x03, 0x04, 1, 2, 3]))
        let results = try await phone.importFiles([zip, PhoneTest.fixture("dkb.csv")])
        #expect(results.map(\.failed) == [true, false])
        #expect(results.first?.displayMessage == "Sparkasse.zip: This ZIP file is damaged or packed in a way Aresium can't read.")
        #expect(ImportWording.summary(results).hasSuffix(" · 1 file failed"))
    }

    /// A Sparkasse-style ZIP of daily CAMT statements and a DKB export saved as Excel import like any bank file
    /// (aresium brief 240; the made-up files are the engine's test set's `zip-camt.zip` and `xlsx-dkb.xlsx`).
    @Test func zipAndExcelBankFilesImport() async throws {
        let phone = try await PhoneTest.backend(chosen: ["groceries"])
        let results = try await phone.importFiles(
            [PhoneTest.fixture("zip-camt.zip"), PhoneTest.fixture("xlsx-dkb.xlsx")])
        #expect(results.allSatisfy { $0.error == nil })
        #expect(results.map(\.added) == [3, 3])
        let again = try await phone.importFiles([PhoneTest.fixture("xlsx-dkb.xlsx")])
        #expect(again.first?.added == 0 && again.first?.already == 3)
        #expect(ImportWording.bankFileProblem("xls", language: .english).contains(".xlsx"))
    }

    // MARK: sorting and learning

    @Test func aSwitchLearnsTheMerchantAndAsksAboutTheOthers() async throws {
        let phone = try await PhoneTest.backend(chosen: ["groceries", "hobbies"])
        _ = try await phone.importFiles([PhoneTest.vrBank([
            ("01.10.2026", "Fiktiv Laden", "Einkauf", -500),
            ("08.10.2026", "Fiktiv Laden", "Einkauf", -700),
            ("15.10.2026", "Fiktiv Laden", "Einkauf", -900),
            ("16.10.2026", "REWE Markt GmbH", "REWE SAGT DANKE", -2000),
        ])])
        var payments = try await phone.ledger.payments()
        // One of the others was set by hand before: it is never moved.
        try await phone.ledger.setCategory(payments[2].id, category: "groceries", source: .manual)

        let result = try await phone.switchCategory(id: payments[0].id, to: "Hobbies")
        #expect(result.detail.category == "Hobbies" && result.detail.categorySource == "single")
        let followUp = try #require(result.followUp)
        #expect(followUp.count == 1 && followUp.shop == "Fiktiv Laden" && followUp.category == "Hobbies")
        #expect(try await phone.ledger.learned().isEmpty)

        try await followUp.apply()
        payments = try await phone.ledger.payments()
        #expect(payments.map(\.category) == ["hobbies", "hobbies", "groceries", "groceries"])
        #expect(payments.map(\.categorySource) == [.manual, .learned, .manual, .starter])

        // A new payment of that merchant follows the learned rule.
        _ = try await phone.importFiles([PhoneTest.vrBank([("20.10.2026", "Fiktiv Laden", "Einkauf", -300)], name: "next.csv")])
        let newest = try #require(try await phone.ledger.payments().last)
        #expect(newest.category == "hobbies" && newest.categorySource == .learned)
    }

    @Test func noQuestionWhenTheMerchantHasNoOtherPayments() async throws {
        let phone = try await PhoneTest.backend(chosen: ["groceries", "hobbies"])
        _ = try await phone.importFiles([PhoneTest.vrBank([("01.10.2026", "Fiktiv Laden", "Einkauf", -500)])])
        let payment = try #require(try await phone.ledger.payments().first)
        let result = try await phone.switchCategory(id: payment.id, to: "Hobbies")
        #expect(result.followUp == nil)
    }

    @Test func theDetailStoreAsksAndClosesWithTheAnswer() async throws {
        let phone = try await PhoneTest.backend(chosen: ["groceries", "hobbies"])
        _ = try await phone.importFiles([PhoneTest.vrBank([
            ("01.10.2026", "Fiktiv Laden", "Einkauf", -500), ("02.10.2026", "Fiktiv Laden", "Einkauf", -600),
        ])])
        let dashboard = DashboardStore(phone: phone)
        await dashboard.reload()
        let transaction = try #require(dashboard.dashboard?.transactions.first)
        let detail = dashboard.transactionDetailStore(for: transaction)
        await detail.load()
        detail.beginRecategorisation()
        detail.select("Hobbies")
        await detail.save()
        #expect(detail.followUp?.count == 1 && detail.showsRecategorisation)    // asked in the open sheet
        await detail.answerFollowUp(.all)
        #expect(detail.followUp == nil && !detail.showsRecategorisation)
        #expect(dashboard.dashboard?.transactions.allSatisfy { $0.categoryName == "Hobbies" } == true)
    }

    @Test func addListsUnderMoreCategoriesOrMovesToTheFirst() async throws {
        let phone = try await PhoneTest.backend(chosen: ["groceries", "household", "gifts"])
        _ = try await phone.importFiles([PhoneTest.vrBank([("01.10.2026", "REWE Markt GmbH", "REWE", -2000)])])
        let id = try #require(try await phone.ledger.payments().first?.id)
        let tagged = try await phone.saveTags(id: id, categories: ["Household"], dropCurrent: false).detail
        #expect(tagged.category == "Groceries" && tagged.tags == ["Household"])
        let moved = try await phone.saveTags(id: id, categories: ["Gifts", "Household"], dropCurrent: true).detail
        #expect(moved.category == "Gifts" && moved.tags == ["Household"] && moved.categorySource == "manual")
        let dashboard = try await phone.dashboard()
        #expect(dashboard.transactions.first?.categoriesIn == ["Gifts", "Household"])
    }

    @Test func paypalsBankLinesAreOwnTransfersOnceItsExportIsThere() async throws {
        let phone = try await PhoneTest.backend(chosen: ["groceries", "shopping"])
        _ = try await phone.importFiles([PhoneTest.vrBank([
            ("03.10.2026", "PayPal Europe S.a.r.l. et Cie S.C.A", "Ihr Einkauf bei Fiktivladen", -1890),
        ])])
        #expect(try await phone.ledger.payments().first?.category == nil)
        let paypal = """
        Datum,Name,Typ,Währung,Brutto,Netto,Transaktionscode,Auswirkung auf Guthaben
        03.10.2026,Fiktivladen,Allgemeine Zahlung,EUR,"-18,90","-18,90",FICTIONAL-PAY-9,Debit
        03.10.2026,Fiktivladen,Bankgutschrift auf PayPal-Konto,EUR,"18,90","18,90",FICTIONAL-FUND-9,Credit
        """
        _ = try await phone.importFiles([ImportFile(name: "paypal.csv", data: Data(paypal.utf8))])
        let payments = try await phone.ledger.payments()
        let bankLine = try #require(payments.first { $0.source == "bank" })
        // An older payment re-sorted because the new import changed it (structural).
        #expect(bankLine.category == "own-transfers" && bankLine.categorySource == .structural)
        let dashboard = try await phone.dashboard()
        #expect(dashboard.total.expense == 18.9)       // counted once, as PayPal's purchase
    }

    // MARK: categories

    @Test func tickingSortsWhatWaitedAndUntickingAsksWhereTheyGo() async throws {
        let phone = try await PhoneTest.backend(chosen: ["rent"])
        _ = try await phone.importFiles([PhoneTest.vrBank([
            ("01.10.2026", "REWE Markt GmbH", "REWE", -2000), ("02.10.2026", "Fiktiv Hausverwaltung", "Miete", -78000),
        ])])
        #expect(phone.summary.unsorted == 1)
        let changes = ChangeCounter()
        let picker = CategoryPickerModel(phone: phone) { changes.count += 1 }
        await picker.load()
        #expect(picker.groups.first?.title == "Everyday" && picker.groups.first?.items.first?.name == "Groceries")
        await picker.toggle("groceries")
        #expect(await picker.flush())
        #expect(phone.summary.unsorted == 0 && changes.count == 1)

        await picker.toggle("groceries")                      // it has a payment: asks first
        let untick = try #require(picker.untick)
        #expect(untick.count == 1 && untick.targets.map(\.id) == ["rent", CategoryCatalog.savings] && untick.notSortedName == "Not sorted")
        await picker.resolveUntick(moveTo: nil)
        #expect(await picker.flush())
        #expect(picker.list?.isChosen("groceries") == false)
        let rewe = try #require(try await phone.ledger.payments().first { $0.counterparty == "REWE Markt GmbH" })
        #expect(rewe.category == nil && rewe.categorySource == .none)

        picker.newName = "  Fictional club  "
        await picker.addCustom(side: .spend)
        #expect(picker.custom.map(\.name) == ["Fictional club"] && picker.newName.isEmpty)
        picker.newName = "lebensmittel"
        await picker.addCustom(side: .spend)
        #expect(picker.problem == nil && picker.notice == "Groceries is ticked." && picker.newName.isEmpty)
        await picker.flush()
    }

    @Test func untickingIntoAnotherCategoryMovesThePaymentsByHand() async throws {
        let phone = try await PhoneTest.backend(chosen: ["groceries", "household"])
        _ = try await phone.importFiles([PhoneTest.vrBank([("01.10.2026", "REWE Markt GmbH", "REWE", -2000)])])
        try await phone.unchoose("groceries", moveTo: "household")
        let payment = try #require(try await phone.ledger.payments().first)
        #expect(payment.category == "household" && payment.categorySource == .manual)
    }

    @Test func categoryNamesFollowTheLanguageAndStayUnique() async throws {
        let catalog = try await PhoneTest.engine().catalog()
        let chosen = [ChosenCategory(id: "groceries", order: 0), ChosenCategory(id: "custom-1", name: "Climbing", order: 1)]
        let german = PhoneCategoryList(catalog: catalog, chosen: chosen, language: .german)
        #expect(german.name(of: "groceries") == "Lebensmittel" && german.id(named: "Lebensmittel") == "groceries")
        #expect(german.name(of: "own-transfers") == "Eigene Umbuchungen" && german.notSortedName == "Nicht sortiert")
        #expect(german.sourceCategories.map(\.name) == ["Lebensmittel", "Climbing", "Sparen & Anlegen", "Eigene Umbuchungen"])
        #expect(german.sourceCategories.last?.excludeFromTotals == true)
        let english = PhoneCategoryList(catalog: catalog, chosen: chosen, language: .english)
        #expect(english.id(named: "Climbing") == "custom-1" && english.id(named: "Lebensmittel") == nil)
        #expect(throws: LedgerError.nameTaken) { try english.checkedName("Lebensmittel") }
        #expect(throws: LedgerError.nameTaken) { try english.checkedName("climbing") }
        #expect(throws: LedgerError.nameTaken) { try english.checkedName("Uncategorised") }
        #expect(throws: LedgerError.emptyName) { try english.checkedName("   ") }
        #expect(try english.checkedName(" Bouldern ") == "Bouldern")
        #expect(german.groups.flatMap(\.items).contains { $0.name == "Lebensmittel" && $0.chosen })
        #expect(CategoryGroup.title("Something new") == "Something new")
    }

    // MARK: the dashboard

    @Test func theDashboardIsBuiltFromTheStoreAndPublishedForTheWidget() async throws {
        let phone = try await PhoneTest.backend(chosen: ["groceries", "salary"])
        _ = try await phone.importFiles([PhoneTest.vrBank([
            ("01.10.2026", "Fiktiv Werke GmbH", "Gehalt Oktober", 200000),
            ("02.10.2026", "REWE Markt GmbH", "REWE", -2345),
            ("03.10.2026", "Fiktiv Laden", "Einkauf", -500),
        ])])
        let dashboard = DashboardStore(phone: phone)
        await dashboard.reload()
        let loaded = try #require(dashboard.dashboard)
        #expect(loaded.months.map(\.key) == ["2026-10"] && loaded.months.first?.partial == true)
        #expect(loaded.total.expense == 28.45 && loaded.total.income == 2000)
        #expect(loaded.pick.spend.contains("Groceries") && loaded.pick.income.contains("Salary & side jobs"))
        #expect(loaded.pick.income.contains("Own transfers"))
        let snapshot = try #require(dashboard.widgetPublisher.store.load())
        #expect(snapshot.phone && snapshot.expense == 28.45)   // the iPhone's, not the login's
    }

    @Test func importWordingSaysWhatHappened() {
        let results = [PhoneImportResult(name: "a.csv", added: 12, already: 3, sorted: 10, waiting: 2),
                       PhoneImportResult(name: "b.zip", error: .bankFile(code: "zip", message: ""))]
        #expect(ImportWording.summary(results)
                == "12 new · 3 already there · 10 sorted · 2 not sorted · 1 file failed")
        #expect(ImportWording.bankFileProblem("noTable") == "No table of payments was found in this file.")
    }
}

@MainActor
final class ChangeCounter { var count = 0 }

@MainActor
final class PhoneActivity: ImportBackgroundActivity {
    func begin(expiration: @escaping @MainActor () -> Void) {}
    func end() {}
}
