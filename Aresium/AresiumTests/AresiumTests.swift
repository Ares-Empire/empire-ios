import Foundation
import Security
import CoreText
import UIKit
import Testing
@testable import Aresium

@MainActor
struct AresiumTests {
    @Test func sampleDecodesAndRoundTrips() throws {
        let dashboard = try Dashboard.sample()
        #expect(dashboard.version == 2)
        #expect(dashboard.months.map(\.key) == ["2026-08", "2026-09", "2026-10"])
        #expect(dashboard.months.map(\.partial) == [false, false, true])
        #expect(dashboard.transactions.count == 25)
        #expect(dashboard.categories.contains { $0.kind == .income })
        #expect(dashboard.categories.contains { $0.kind == .transfer })
        #expect(dashboard.transactions.first { $0.id == "sample-21" }?.incomeBuckets == ["Refunds"])
        #expect(dashboard.transactions.first { $0.id == "sample-24" }?.incomeBuckets == ["Other"])
        let roundTrip = try Dashboard.decode(JSONEncoder().encode(dashboard))
        #expect(roundTrip.total.expense == dashboard.total.expense)
        #expect(roundTrip.transactions.map(\.id) == dashboard.transactions.map(\.id))
        for month in dashboard.months {
            let data = try #require(dashboard.byMonth[month.key])
            #expect(data.dayExpense.count == month.days)
            #expect(data.dayIncome.count == month.days)
            #expect(data.dayBalance.count == month.days)
        }
        for series in Array(dashboard.spend.values) + Array(dashboard.income.values) {
            #expect(series.months.count == dashboard.months.count)
            for month in dashboard.months { #expect(series.days[month.key]?.count == month.days) }
        }
    }

    @Test func rejectsDifferentAPIVersion() throws {
        let data = try JSONEncoder().encode(Dashboard.sample())
        let json = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\"version\":2", with: "\"version\":1")
        #expect(throws: DashboardError.self) { try Dashboard.decode(Data(json.utf8)) }
    }

    @Test func categoryMonthsKeepWebsiteOrderAndFilterZeroValues() async throws {
        let store = sampleStore()
        await store.reload()
        #expect(store.months(category: "Groceries", side: .expenses).map(\.month.key) == ["2026-08", "2026-09", "2026-10"])
        #expect(store.months(category: "Groceries", side: .expenses).map(\.total) == [107, 162.5, 147.1])
        #expect(store.months(category: "Savings", side: .income).map(\.month.key) == ["2026-09", "2026-10"])
        #expect(store.months(category: "Savings", side: .income).map(\.total) == [100, 2500])
        #expect(store.months(category: "Uncategorised", side: .expenses).isEmpty)
        #expect(store.months(category: "Missing", side: .income).isEmpty)
        #expect(store.error == nil)
        #expect(!store.isLoading)
    }

    @Test func spendTransactionsFilterSortAndMarkAddedTags() async {
        let store = sampleStore()
        await store.reload()
        let rows = store.transactions(category: "Groceries", month: "2026-10", side: .expenses)
        #expect(rows.map(\.id) == ["sample-19", "sample-21", "sample-22", "sample-23"])
        #expect(rows.map(\.transaction.day) == [3, 8, 12, 15])
        #expect(rows.map(\.tagged) == [false, false, true, false])
        #expect(rows[1].transaction.amount == 12.4)
        #expect(store.transactions(category: "Groceries", month: "2026-07", side: .expenses).isEmpty)
    }

    @Test func incomeTransactionsUseServerBucketMembershipAndPrimaryBucket() async {
        let store = sampleStore()
        await store.reload()
        let added = store.transactions(category: "Savings", month: "2026-10", side: .income)
        #expect(added.map(\.id) == ["sample-17"])
        #expect(added.map(\.tagged) == [true])
        #expect(store.transactions(category: "Salary", month: "2026-10", side: .income).map(\.tagged) == [false])
        let refunds = store.transactions(category: "Refunds", month: "2026-10", side: .income)
        #expect(refunds.map(\.id) == ["sample-21"])
        #expect(refunds.map(\.tagged) == [false])
        #expect(store.transactions(category: "Other", month: "2026-10", side: .income).map(\.id) == ["sample-24"])
    }

    @Test func totalsAndChartsAreReadFromContract() async throws {
        let store = sampleStore()
        await store.reload()
        let dashboard = try #require(store.dashboard)
        #expect(store.currentMonth?.key == "2026-10")
        #expect(store.rangeLabel(current: true) == "October 2026")
        #expect(store.rangeLabel(current: false) == "August 2026 – October 2026")
        #expect(store.totals(current: true)?.expense == 935.1)
        #expect(store.totals(current: true)?.income == 2537.4)
        #expect(store.totals(current: false)?.income == dashboard.total.income)
        // These overlapping rows must never become the headline income total.
        #expect(store.rows(side: .income, current: true).map(\.total) == [2500, 2500, 25, 12.4])
        #expect(store.startChart(side: .expenses, current: true).map(\.value) == dashboard.byMonth["2026-10"]?.dayExpense)
        #expect(store.startChart(side: .income, current: false).map(\.value) == dashboard.overview.income)
        #expect(store.categoryChart("Groceries", side: .expenses).map(\.value) == dashboard.spend["Groceries"]?.months)
        #expect(store.category("Refunds", side: .income)?.icon == "RotateCcw")
    }

    @Test func failedReloadPreservesStaleDashboard() async throws {
        let (store, _, work) = try await phoneDetail()
        let stale = try #require(store.dashboard?.transactions.first)
        work.intercept[.dashboard] = { throw PhoneWork.Failure() }
        await store.reload()
        #expect(store.dashboard?.transactions.first?.id == stale.id)
        #expect(store.error != nil && !store.isLoading)
        store.clear()
        #expect(store.dashboard == nil && store.error == nil)
    }

    @Test func formattingMatchesWebsite() {
        #expect(Money.total(1234.56) == "€1,235")
        #expect(Money.total(12.5) == "€13")
        #expect(Money.total(0) == "€0")
        #expect(Money.transaction(-1234.5) == "−1,234.50")
        #expect(Money.transaction(12.4) == "+12.40")
        #expect(CategorySymbol.name(for: "ShoppingCart") == "cart")
        #expect(CategorySymbol.name(for: "NewIcon") == "tag")
        let days = (0..<23).map { ChartPoint(index: $0, label: String($0 + 1), value: 0) }
        #expect(ChartAxis.ticks(days) == [0, 5, 10, 15, 20, 22])
        #expect(ChartAxis.ticks(Array(days.prefix(3))) == [0, 1, 2])
        #expect(ChartAxis.ticks([]).isEmpty)
        // One month of data: the chart gets a range around its one point (a line of one point draws nothing).
        #expect(ChartAxis.singlePointDomain([ChartPoint(index: 0, label: "Feb", value: 29.57)]) == -1...1)
        #expect(ChartAxis.singlePointDomain(Array(days.prefix(2))) == nil)
        #expect(ChartAxis.singlePointDomain([]) == nil)
    }

    @Test func bundledFontsAndCategorySymbolsResolve() {
        AppFont.register()
        for name in [AppFont.textName, AppFont.numberName] {
            let font = CTFontCreateWithName(name as CFString, 16, nil)
            #expect(CTFontCopyPostScriptName(font) as String == name)
        }
        for icon in ["Beer", "CircleHelp", "Code", "Dumbbell", "GraduationCap", "Handshake", "House",
                     "Laptop", "Palmtree", "Pill", "Receipt", "Repeat", "RotateCcw", "Scissors", "Shirt",
                     "ShoppingBag", "ShoppingCart", "SprayCan", "Tag", "TrainFront", "TrendingUp", "Tv",
                     "Users", "Utensils", "Wallet"] {
            #expect(UIImage(systemName: CategorySymbol.name(for: icon)) != nil)
        }
    }

    @Test func detailDecodesAndFormatsWebsiteRows() throws {
        let detail = try TransactionDetail.bundledSample()
        #expect(detail.id == "fictional-detail" && detail.currency == "EUR")
        #expect(detail.valueDate == "2026-10-03" && detail.balance == 1420.75)
        #expect(detail.category == "Groceries" && detail.categoryColor == "#E8B85C")
        #expect(detail.tags == ["Dining"] && detail.categorySource == "starter" && detail.categorized)
        #expect(detail.counterparty == "Sample Market" && detail.account == "Sample current account")
        #expect(detail.iban == nil && detail.source == "bank")
        #expect(detail.externalId == "fictional-export-001")
        #expect(detail.signedAmount == "−42.50")
        #expect(detail.originalRows?.first { $0.label == "Amount" }?.value == "-42.5")
        #expect(detail.originalRows?.first { $0.label == "Note" }?.value == "—")
        let page = PaymentPage(detail, language: .english)
        #expect(page.rows.first { $0.label == "Balance after" }?.value == "€1,420.75")
        let roundTrip = try JSONDecoder().decode(TransactionDetail.self, from: JSONEncoder().encode(detail))
        #expect(roundTrip.raw == detail.raw)
    }

    @Test func emptyDetailRowsAreHiddenAndZeroBalanceIsShown() throws {
        var json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(TransactionDetail.bundledSample())) as? [String: Any])
        for field in ["valueDate", "counterparty", "categorySource", "account", "iban"] { json[field] = NSNull() }
        json["balance"] = 0
        json["description"] = ""
        json["currency"] = "USD"
        json["raw"] = ["nested": ["sample": true], "list": [1, 2], "empty": ""]
        let detail = try JSONDecoder().decode(TransactionDetail.self, from: JSONSerialization.data(withJSONObject: json))
        let page = PaymentPage(detail, language: .english)
        #expect(page.account == nil && page.categoryReason == nil && detail.signedAmount == ForeignMoney.payment(-42.5, currency: "USD"))
        #expect(page.rows.first { $0.label == "Balance after" }?.value == "€0.00")
        #expect(detail.originalRows?.first { $0.label == "empty" }?.value == "—")
    }

    @Test func choicesUseServerPickOrderForEachSign() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("server-dashboard.sample.json")
        let dashboard = try Dashboard.decode(Data(contentsOf: url))
        #expect(dashboard.recategorisationChoices(amount: -1).map(\.name) == dashboard.pick.spend)
        #expect(dashboard.recategorisationChoices(amount: 0).map(\.name) == dashboard.pick.spend)
        #expect(dashboard.recategorisationChoices(amount: 1).map(\.name) == dashboard.pick.income)
        #expect(dashboard.pick.spend.first == "Rent" && dashboard.categories.first?.name == "Groceries")
        #expect(!dashboard.recategorisationChoices(amount: 1).contains { $0.name == "Refunds" || $0.name == "Other" })
    }

    @Test(arguments: ["switch", "add", "drop"])
    func successfulChangeShowsReturnedDetailAndReloadsDashboard(action: String) async throws {
        let (dashboard, store, work) = try await phoneDetail()
        store.beginRecategorisation()
        #expect(store.extras == ["Household"])
        if action == "switch" { store.select("Hobbies") }
        else {
            store.mode = .add
            store.select("Gifts")
            store.select("Groceries")
            #expect(store.extras == ["Household", "Gifts"])
        }
        let before = work.calls.count
        await store.save(dropCurrent: action == "drop")
        if action == "add" { await store.answerRemoveCurrent(remove: false) }
        let expected = ["switch": "Hobbies", "add": "Groceries", "drop": "Household"][action]
        #expect(store.detail?.category == expected)
        if action != "add" { #expect(store.detail?.categorySource == "manual") }
        #expect(!store.showsRecategorisation && !store.isSaving && store.saveError == nil)
        #expect(Array(work.calls.dropFirst(before)) == [.change, .dashboard])
        #expect(dashboard.dashboard?.transactions.first?.categoryName == expected)
        if action != "switch" {
            let names = dashboard.dashboard?.transactions.first?.categoriesIn ?? []
            #expect(names.contains("Household") && names.contains("Gifts"))
            #expect(names.contains("Groceries") == (action == "add"))
        }
    }

    @Test(arguments: ["switch", "add"])
    func failedChangeKeepsSheetSelectionsAndError(action: String) async throws {
        let (_, store, work) = try await phoneDetail()
        store.beginRecategorisation()
        if action == "switch" { store.select("Hobbies") }
        else { store.mode = .add; store.select("Gifts") }
        work.intercept[.change] = { throw PhoneWork.Failure() }
        let before = work.calls.count
        await store.save()
        if action == "add" { await store.answerRemoveCurrent(remove: false) }
        #expect(store.showsRecategorisation && store.saveError == "Fictional store failure" && !store.isSaving)
        #expect(store.detail?.category == "Groceries")
        #expect(store.target == (action == "switch" ? "Hobbies" : nil))
        #expect(store.extras == (action == "switch" ? ["Household"] : ["Household", "Gifts"]))
        #expect(Array(work.calls.dropFirst(before)) == [.change])
    }

    @Test func savingDisablesSelectionsAndDuplicateSubmissions() async throws {
        let (_, store, work) = try await phoneDetail()
        store.beginRecategorisation()
        store.select("Hobbies")
        let gate = TestSuspension()
        work.intercept[.change] = { try await gate.sleep() }
        let saving = Task { await store.save() }
        await gate.entered()
        #expect(store.isSaving && !store.canSave && !store.canRemoveCurrent)
        store.select("Gifts")
        #expect(store.target == "Hobbies")
        await store.save()
        #expect(work.count(.change) == 1)
        gate.release()
        await saving.value
        #expect(!store.isSaving && !store.showsRecategorisation)
    }

    @Test func successfulSaveSupersedesDashboardRefreshThatPredatesIt() async throws {
        let (dashboard, store, work) = try await phoneDetail()
        store.beginRecategorisation()
        store.select("Hobbies")
        let gate = TestSuspension()
        work.intercept[.dashboard] = { try await gate.sleep(); throw PhoneWork.Failure() }
        let oldReload = Task { await dashboard.reload() }
        await gate.entered()
        let before = work.calls.count
        await store.save()
        #expect(Array(work.calls.dropFirst(before)) == [.change, .dashboard])
        #expect(dashboard.error == nil && !dashboard.isLoading)
        gate.release()
        await oldReload.value
        #expect(dashboard.error == nil)
        #expect(dashboard.dashboard?.transactions.first?.categoryName == "Hobbies")
    }

    @Test func sampleDetailUsesSelectedRowAndCannotMutate() async throws {
        let dashboard = sampleStore()
        await dashboard.reload()
        for transaction in try #require(dashboard.dashboard).transactions {
            let store = dashboard.transactionDetailStore(for: transaction)
            await store.load()
            #expect(store.detail?.id == transaction.id && store.detail?.place == transaction.place)
            #expect(store.detail?.amount == transaction.amount && store.detail?.bookingDate == transaction.date)
            store.beginRecategorisation()
            store.select(try #require(store.choices.first { $0.name != store.detail?.category }).name)
            await store.save()
            #expect(store.showsRecategorisation && store.saveError == "Not available with sample data")
            store.mode = .add
            await store.save()
            #expect(store.saveError == "Not available with sample data")
        }
    }

    private func sampleStore() -> DashboardStore { DashboardStore(sample: try! Dashboard.sample()) }

    @Test func importReaderSkipsOtherExtensionsAndAcceptsUppercase() throws {
        let directory = try importDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let csv = directory.appendingPathComponent("bank.CSV")
        let xml = directory.appendingPathComponent("paypal.XmL")
        try Data("fictional csv".utf8).write(to: csv)
        try Data("<fictional />".utf8).write(to: xml)
        let ignored = directory.appendingPathComponent("missing.pdf")
        #expect(try ImportFileReader.read([ignored, csv, xml]).map(\.name) == ["bank.CSV", "paypal.XmL"])
        #expect(throws: ImportFileError.self) { try ImportFileReader.read([ignored]) }
    }

    @Test func importReaderBoundsRawBytesAndNamesOversizeFile() throws {
        let directory = try importDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("large.csv")
        try Data(repeating: 65, count: ImportFileReader.maximumBytes).write(to: url)
        #expect(try ImportFileReader.read([url]).first?.data.count == ImportFileReader.maximumBytes)
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data([65]))
        try handle.close()
        do {
            _ = try ImportFileReader.read([url])
            Issue.record("Expected the raw file size guard")
        } catch { #expect(error.localizedDescription == "large.csv is too large (max 25 MB)") }
    }

    @Test func importFailureShowsStoreError() async throws {
        let (_, imports, work) = try await phoneImports()
        work.intercept[.importFiles] = { throw PhoneWork.Failure() }
        imports.debugImport([bank()])
        await imports.importAndWait()
        #expect(imports.banner?.message == "Fictional store failure")
        #expect(imports.banner?.success == false && !imports.isBusy)
        #expect(work.calls == [.importFiles])
    }

    @Test func successfulImportReloadsDashboardEvenWithFailedFiles() async throws {
        let (store, imports, work) = try await phoneImports()
        imports.debugImport([bank(), badBank()])
        await imports.importAndWait()
        #expect(work.calls == [.importFiles, .dashboard])
        #expect(store.dashboard?.transactions.count == 1)
        #expect(imports.banner?.results.count == 2)
        #expect(imports.banner?.message.contains("1 file") == true)
        #expect(imports.banner?.success == false && !imports.isBusy)
    }

    @Test func filesReceivedBeforeStoreOpensWaitUnreadAndAreImportedTogether() async throws {
        let store = DashboardStore()
        let imports = ImportStore(dashboard: store, bannerScheduler: ImportTestTimer().schedule)
        let directory = try importDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = directory.appendingPathComponent("bank.csv")
        let second = directory.appendingPathComponent("second.csv")
        await imports.receive([first])
        await imports.receive([second])
        #expect(imports.banner == nil && imports.waitingCount == 0)
        try bank().data.write(to: first)
        try bank(name: "second.csv", day: "02.10.2026").data.write(to: second)
        let phone = try await PhoneTest.backend(chosen: ["groceries"])
        let work = PhoneWork(phone)
        store.use(phone)
        await imports.storeOpened()
        #expect(work.calls == [.importFiles, .dashboard])
        #expect(imports.banner?.results.map(\.name) == ["bank.csv", "second.csv"])
        #expect(store.dashboard?.transactions.count == 2 && imports.banner?.success == true)
        await imports.storeOpened()
        #expect(work.count(.importFiles) == 1)
    }

    @Test func importRefreshSupersedesAnOlderDashboardRequest() async throws {
        let (store, imports, work) = try await phoneImports()
        let gate = TestSuspension()
        work.intercept[.dashboard] = { try await gate.sleep(); throw PhoneWork.Failure() }
        let oldReload = Task { await store.reload() }
        await gate.entered()
        imports.debugImport([bank()])
        await imports.importAndWait()
        #expect(store.dashboard?.transactions.count == 1)
        gate.release()
        await oldReload.value
        #expect(store.error == nil && store.dashboard?.transactions.count == 1)
        #expect(work.calls == [.dashboard, .importFiles, .dashboard])
    }

    @Test func incomingURLsAreAutomaticallyBatchedWhenStoreIsOpen() async throws {
        let batch = TestSignal()
        let (store, _, work) = try await phoneImports()
        let imports = ImportStore(dashboard: store, bannerScheduler: ImportTestTimer().schedule,
                                  batchSleep: { await batch.wait() })
        let directory = try importDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        for file in [bank(), bank(name: "second.csv", day: "02.10.2026")] {
            let url = directory.appendingPathComponent(file.name)
            try file.data.write(to: url)
            await imports.receive([url])
        }
        #expect(work.calls.isEmpty)
        batch.send()
        await imports.pendingImportsFinished()
        #expect(work.calls == [.importFiles, .dashboard])
        #expect(imports.banner?.results.map(\.name) == ["bank.csv", "second.csv"])
        #expect(!imports.isBusy)
    }

    @Test func sampleImportButtonAndSharedFilesShowUnavailableWithoutReading() async {
        let imports = ImportStore(dashboard: sampleStore(), bannerScheduler: ImportTestTimer().schedule)
        imports.showSampleUnavailable()
        #expect(imports.banner?.message == "Not available with sample data")
        await imports.receive([URL(fileURLWithPath: "/nonexistent/bank.csv")])
        #expect(imports.banner?.message == "Not available with sample data")
        #expect(!imports.isBusy)
    }

    @Test func anAlreadyStartedImportMustBeAwaitedSeparately() async throws {
        let (_, imports, work) = try await phoneImports()
        let gate = TestSuspension()
        work.intercept[.importFiles] = { try await gate.sleep() }
        imports.debugImport([bank()])
        let first = Task { await imports.importPendingFiles() }
        await gate.entered()
        await imports.importPendingFiles()
        #expect(imports.isBusy && imports.banner == nil)
        gate.release()
        await imports.pendingImportsFinished()
        await first.value
        #expect(!imports.isBusy && imports.banner?.success == true)
    }

    /// Reproduces the load failure without a slow machine: the banner's clock can expire while reload is suspended.
    /// Import completion waits for reload; it does not promise that the earlier banner is still showing.
    @Test(arguments: [false, true])
    func bannerTimeIsIndependentOfImportCompletion(expireDuringReload: Bool) async throws {
        let (dashboard, _, work) = try await phoneImports()
        let timer = ImportTestTimer()
        let imports = ImportStore(dashboard: dashboard, bannerScheduler: timer.schedule)
        let gate = TestSuspension()
        work.intercept[.dashboard] = { try await gate.sleep() }
        imports.debugImport([bank()])
        let importing = Task { await imports.importAndWait() }
        await gate.entered()
        #expect(imports.isBusy && imports.banner?.success == true)
        #expect(timer.delays == [.milliseconds(4500)])
        if expireDuringReload { timer.advance(by: .milliseconds(4500)) }
        #expect((imports.banner == nil) == expireDuringReload)
        gate.release()
        await importing.value
        #expect(!imports.isBusy)
        #expect((imports.banner == nil) == expireDuringReload)
        imports.dismiss()
    }

    @Test func successfulBannerDismissesAtItsDeadlineAndReplacementCancelsTheOldOne() {
        let timer = ImportTestTimer()
        let imports = ImportStore(dashboard: sampleStore(), bannerScheduler: timer.schedule)
        imports.show("First", success: true)
        timer.advance(by: .milliseconds(4499))
        #expect(imports.banner?.message == "First")
        imports.show("Second", success: true)
        timer.advance(by: .milliseconds(1))
        #expect(imports.banner?.message == "Second")
        timer.advance(by: .milliseconds(4499))
        #expect(imports.banner == nil)
    }

    @Test func failedImportBannerPersistsUntilDismissed() async throws {
        let timer = ImportTestTimer()
        let imports = ImportStore(dashboard: sampleStore(), bannerScheduler: timer.schedule)
        imports.showSampleUnavailable()
        #expect(imports.banner != nil)
        #expect(timer.delays.isEmpty)
        timer.advance(by: .seconds(4.7))
        #expect(imports.banner != nil)
        imports.dismiss()
        #expect(imports.banner == nil)
    }

    @Test func foregroundRefreshUsesFiveMinutes() async throws {
        let (dashboard, _, work) = try await phoneImports()
        await dashboard.refreshOnForeground()
        let loaded = try #require(dashboard.lastSuccessfulLoad)
        await dashboard.refreshOnForeground(now: loaded.addingTimeInterval(299))
        #expect(work.count(.dashboard) == 1)
        await dashboard.refreshOnForeground(now: loaded.addingTimeInterval(301))
        #expect(work.count(.dashboard) == 2)
    }

    @Test func foregroundRefreshDeduplicatesAndPreservesVisibleData() async throws {
        let (dashboard, _, work) = try await phoneImports()
        await dashboard.reload()
        let now = try #require(dashboard.lastSuccessfulLoad).addingTimeInterval(301)
        let gate = TestSuspension()
        work.intercept[.dashboard] = { try await gate.sleep() }
        let refresh = Task { await dashboard.refreshOnForeground(now: now) }
        await gate.entered()
        await dashboard.refreshOnForeground(now: now)
        #expect(dashboard.dashboard != nil && dashboard.isLoading)
        #expect(work.count(.dashboard) == 2)
        gate.release()
        await refresh.value
        #expect(!dashboard.isLoading)
    }

    @Test(arguments: ["load", "save"])
    func importCompletingDuringDetailOperationKeepsTheLoadAndRefusesAStaleSave(operation: String) async throws {
        let (dashboard, detail, work) = try await phoneDetail()
        let category = detail.currentCategory
        detail.beginRecategorisation()
        detail.select("Hobbies")
        let gate = TestSuspension()
        work.intercept[operation == "save" ? .change : .detail] = { try await gate.sleep() }
        let task = Task {
            if operation == "save" { await detail.save() }
            else { await detail.load() }
        }
        await gate.entered()
        let imports = ImportStore(dashboard: dashboard, bannerScheduler: ImportTestTimer().schedule)
        imports.debugImport([PhoneTest.vrBank([("02.10.2026", "Fictional Kiosk", "Newspaper", -250)])])
        await imports.importAndWait()
        #expect(imports.banner?.success == true)
        gate.release()
        await task.value
        #expect(detail.detail != nil && detail.loadError == nil)
        if operation == "save" {
            #expect(detail.saveError == BatchChangeError.changed.errorDescription)
            #expect(detail.showsRecategorisation && detail.currentCategory == category)
            #expect(work.count(.dashboard) == 2)
        } else {
            #expect(detail.saveError == nil)
        }
    }

    @Test func failedBatchRetriesAndDiscardClearsQueue() async throws {
        let (_, imports, work) = try await phoneImports()
        work.intercept[.importFiles] = { throw PhoneWork.Failure() }
        imports.debugImport([bank()])
        await imports.importAndWait()
        #expect(imports.waitingCount == 1 && imports.canRetry)
        #expect(imports.banner?.files == ["bank.csv: Fictional store failure"])
        await imports.importAndWait()
        #expect(work.count(.importFiles) == 2 && imports.waitingCount == 0 && !imports.canRetry)
        imports.debugImport([bank()])
        imports.discard()
        #expect(imports.waitingCount == 0 && imports.banner == nil)
    }

    @Test func partialImportRetriesOnlyFailedFiles() async throws {
        let (dashboard, imports, work) = try await phoneImports()
        let phone = try #require(dashboard.phone)
        let archive = try PhoneTest.fixture("zip-unknown-fiktivbank.zip")
        imports.debugImport([bank(), archive])
        await imports.importAndWait()
        #expect(imports.waitingCount == 1)
        #expect(imports.banner?.results.map(\.name) == ["bank.csv", archive.name])
        #expect(imports.banner?.results.map(\.added) == [1, 0])

        // Once the file's columns have been checked separately, the archive can be read on retry.
        let csv = try PhoneTest.fixture("unknown-fiktivbank.csv")
        let guess = try #require(try await phone.engine.readBankFile(csv.data, layouts: []).needsLayout)
        let layout = try #require(guess.layout)
        try await phone.saveLayout(layout)
        await imports.importAndWait()
        #expect(work.count(.importFiles) == 2)
        #expect(imports.banner?.results.map(\.name) == [archive.name])
        #expect(imports.banner?.results.map(\.added) == [4])
        #expect(imports.waitingCount == 0 && imports.banner?.success == true)
    }

    @Test func discardingTheFailedFileKeepsTheSuccessfulImportsOffers() async throws {
        let phone = try await PhoneTest.backend()
        let dashboard = DashboardStore(phone: phone)
        let imports = ImportStore(dashboard: dashboard, bannerScheduler: ImportTestTimer().schedule)
        let archive = try PhoneTest.fixture("zip-unknown-fiktivbank.zip")
        imports.debugImport([bank(), archive])
        await imports.importAndWait()
        try #require(imports.canRetry && imports.asksForCategories && imports.offersQuickSort)

        imports.discard()
        #expect(imports.waitingCount == 0 && imports.banner == nil)
        #expect(imports.asksForCategories && imports.offersQuickSort)

        imports.storeDeleted()
        #expect(!imports.asksForCategories && !imports.offersQuickSort)
    }

    @Test func backgroundExpirationRetainsBatchAndBalancesActivity() async throws {
        let activity = TestImportActivity()
        let phone = try await PhoneTest.backend()
        let dashboard = DashboardStore(phone: phone)
        await dashboard.reload()
        let entered = TestSignal()
        let resume = TestSignal()
        phone.beforeSort = {
            entered.send()
            // The import's ledger save is already committed. Leave the follow-up due.
            await resume.wait()
            try Task.checkCancellation()
        }
        let imports = ImportStore(dashboard: dashboard, background: activity, bannerScheduler: ImportTestTimer().schedule)
        imports.debugImport([bank()])
        let task = Task { await imports.importAndWait() }
        await entered.wait()
        #expect(activity.begins == 1)
        activity.expiration?()
        resume.send()
        await task.value
        #expect(activity.ends == 1)
        #expect(imports.canRetry && imports.waitingCount == 1)
        #expect(imports.banner?.message == "Import interrupted. Retry when you return to Aresium.")
        #expect(try await phone.ledger.payments().count == 1)
        #expect(dashboard.dashboard?.transactions.isEmpty == true)
        #expect(!imports.asksForCategories && !imports.offersQuickSort)

        phone.beforeSort = nil
        await imports.importAndWait()
        #expect(activity.begins == 2 && activity.ends == 2)
        #expect(!imports.canRetry && imports.waitingCount == 0)
        #expect(imports.banner?.results.first?.added == 1 && imports.banner?.results.first?.already == 0)
        #expect(try await phone.ledger.payments().count == 1)
        #expect(dashboard.dashboard?.transactions.count == 1 && dashboard.waitsForCategories)
        #expect(imports.asksForCategories && imports.offersQuickSort)
        let record = try #require(try await phone.ledger.importRecords().first)
        try await phone.deleteImport(record.id, plan: phone.deletionPlan(record.id))
        #expect(try await phone.ledger.payments().isEmpty)

    }

    @Test func sharedInboxCleanupNeverDeletesPickerOriginalsOrOutsideFiles() throws {
        let directory = try importDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let container = directory.appendingPathComponent("app")
        let inbox = container.appendingPathComponent("Documents/Inbox")
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        let shared = inbox.appendingPathComponent("bank.csv")
        let picker = inbox.appendingPathComponent("picker.csv")
        let outside = directory.appendingPathComponent("outside.csv")
        for file in [shared, picker, outside] { try Data("fictional".utf8).write(to: file) }
        #expect(try ImportFileReader.read([shared], source: .shared, container: container).count == 1)
        #expect(!FileManager.default.fileExists(atPath: shared.path))
        _ = try ImportFileReader.read([picker], source: .picker, container: container)
        #expect(FileManager.default.fileExists(atPath: picker.path))
        _ = try ImportFileReader.read([outside], source: .shared, container: container)
        #expect(FileManager.default.fileExists(atPath: outside.path))
        let symlink = inbox.appendingPathComponent("link.csv")
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: outside)
        ImportFileReader.removeSharedCopy(symlink, container: container)
        #expect(FileManager.default.fileExists(atPath: outside.path))
        ImportFileReader.clearInbox(container: container)
        #expect(!FileManager.default.fileExists(atPath: picker.path))
        #expect(FileManager.default.fileExists(atPath: outside.path))
    }

    @Test func unreadableSharedCopyIsCleanedUp() throws {
        let container = try importDirectory()
        defer { try? FileManager.default.removeItem(at: container) }
        let file = container.appendingPathComponent("Documents/Inbox/directory.csv")
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
        #expect(throws: (any Error).self) { try ImportFileReader.read([file], source: .shared, container: container) }
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func launchInboxCleanupProtectsTheDocumentOpeningTheApp() throws {
        let container = try importDirectory()
        defer { try? FileManager.default.removeItem(at: container) }
        let inbox = container.appendingPathComponent("Documents/Inbox")
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        let incoming = inbox.appendingPathComponent("incoming.csv")
        let leftover = inbox.appendingPathComponent("leftover.csv")
        for file in [incoming, leftover] { try Data("fictional".utf8).write(to: file) }
        ImportFileReader.clearInbox(container: container, excluding: [incoming])
        #expect(FileManager.default.fileExists(atPath: incoming.path))
        #expect(!FileManager.default.fileExists(atPath: leftover.path))
        _ = try ImportFileReader.read([incoming], source: .shared, container: container)
        #expect(!FileManager.default.fileExists(atPath: incoming.path))
    }

    /// Brief 204: iOS puts the share sheet's copy in `tmp/<bundle id>-Inbox` (an app with scenes); it goes once read,
    /// and leftovers go at the next launch, except the file the launch was opened with.
    @Test func theShareSheetsCopyInTmpIsRemovedToo() throws {
        let container = try importDirectory()
        defer { try? FileManager.default.removeItem(at: container) }
        let inbox = try #require(ImportFileReader.inboxes(container: container).first)
        #expect(inbox.lastPathComponent == "de.ares-empire.aresium-Inbox")
        #expect(inbox.deletingLastPathComponent().lastPathComponent == "tmp")
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        let shared = inbox.appendingPathComponent("Umsaetze.csv")
        let incoming = inbox.appendingPathComponent("incoming.csv")
        let leftover = inbox.appendingPathComponent("leftover.csv")
        let other = container.appendingPathComponent("tmp/other.csv")
        for file in [shared, incoming, leftover, other] { try Data("fictional".utf8).write(to: file) }
        #expect(try ImportFileReader.read([shared], source: .shared, container: container).count == 1)
        #expect(!FileManager.default.fileExists(atPath: shared.path))
        ImportFileReader.clearInbox(container: container, excluding: [incoming])
        #expect(FileManager.default.fileExists(atPath: incoming.path))
        #expect(!FileManager.default.fileExists(atPath: leftover.path))
        _ = try ImportFileReader.read([other], source: .shared, container: container)
        #expect(FileManager.default.fileExists(atPath: other.path), "tmp's other files are not Aresium's copies")
    }

    private func bank(name: String = "bank.csv", day: String = "01.10.2026") -> ImportFile {
        PhoneTest.vrBank([(day, "REWE Markt GmbH", "REWE", -2000)], name: name)
    }

    private func badBank() -> ImportFile {
        ImportFile(name: "bad.xml", data: Data("<fictional />".utf8))
    }

    private func phoneImports() async throws -> (DashboardStore, ImportStore, PhoneWork) {
        let phone = try await PhoneTest.backend(chosen: ["groceries"])
        let dashboard = DashboardStore(phone: phone)
        let imports = ImportStore(dashboard: dashboard, bannerScheduler: ImportTestTimer().schedule)
        return (dashboard, imports, PhoneWork(phone))
    }

    private func phoneDetail() async throws -> (DashboardStore, TransactionDetailStore, PhoneWork) {
        let phone = try await PhoneTest.backend(chosen: ["groceries", "household", "gifts", "hobbies"])
        _ = try await phone.importFiles([bank()])
        let payment = try #require(try await phone.ledger.payments().first)
        _ = try await phone.saveTags(id: payment.id, categories: ["Household"], dropCurrent: false)
        let dashboard = DashboardStore(phone: phone)
        let work = PhoneWork(phone)
        await dashboard.reload()
        let row = try #require(dashboard.dashboard?.transactions.first)
        let detail = dashboard.transactionDetailStore(for: row)
        await detail.load()
        return (dashboard, detail, work)
    }

    private func importDirectory() throws -> URL {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let directory = root.appendingPathComponent("build/03-test-files/\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

}

/// The app must list exactly what the website lists. `server-dashboard.sample.json` is generated by the
/// Aresium server (`npm run sample`), and `server-dashboard.expected.json` holds the website's own answers
/// (web/public/app/data.js) for every category, income bucket and month of that sample. Regenerate both
/// with `node scripts/aresium-fixtures.mjs` when the contract changes.
@MainActor
struct ServerSampleMatchesWebsiteTests {
    private func fixture(_ name: String) throws -> Data {
        try Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent(name))
    }

    @Test func listsMatchTheWebsiteForEveryCategoryBucketAndMonth() async throws {
        let store = DashboardStore(sample: try Dashboard.decode(fixture("server-dashboard.sample.json")))
        await store.reload()
        let dashboard = try #require(store.dashboard)
        #expect(dashboard.overview.expense.count == dashboard.months.count)
        for month in dashboard.months { #expect(dashboard.byMonth[month.key]?.dayExpense.count == month.days) }

        let expected = try #require(try JSONSerialization.jsonObject(with: try fixture("server-dashboard.expected.json")) as? [String: Any])
        var compared = 0
        for (sideKey, side) in [("spend", DashboardSide.expenses), ("income", DashboardSide.income)] {
            for (name, entry) in try #require(expected[sideKey] as? [String: [String: Any]]) {
                let months = try #require(entry["months"] as? [[Any]])
                let rows = store.months(category: name, side: side)
                #expect(rows.map(\.month.key) == months.map { $0[0] as? String }, "\(sideKey) \(name) months")
                #expect(rows.map(\.total) == months.map { ($0[1] as? NSNumber)?.doubleValue }, "\(sideKey) \(name) totals")
                compared += months.count
                for (key, list) in try #require(entry["txns"] as? [String: [[Any]]]) {
                    let txns = store.transactions(category: name, month: key, side: side)
                    #expect(txns.map(\.id) == list.map { $0[0] as? String }, "\(sideKey) \(name) \(key) ids")
                    #expect(txns.map(\.tagged) == list.map { $0[1] as? Bool }, "\(sideKey) \(name) \(key) tagged")
                    compared += list.count
                }
            }
        }
        #expect(compared == 502) // brief 218: fixed costs, paybacks and unsorted demo names
    }
}

@MainActor
private final class TestImportActivity: ImportBackgroundActivity {
    var begins = 0
    var ends = 0
    var expiration: (@MainActor () -> Void)?
    func begin(expiration: @escaping @MainActor () -> Void) { begins += 1; self.expiration = expiration }
    func end() { ends += 1 }
}
