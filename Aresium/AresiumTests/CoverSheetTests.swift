import SwiftUI
import Testing
import UIKit
import UniformTypeIdentifiers
@testable import Aresium

/// A link, a message's tap or an import link while a window is open, in the app's real screen with its real windows (brief 390,
/// `DashboardCover`): nothing typed or picked is lost, nothing under the window changes, and the link is followed once it is
/// closed. Made-up payments.
@MainActor
@Suite(.serialized)
struct CoverSheetTests {
    nonisolated static let links: [AresiumURL] = [.category("Groceries"), .review("2026-08"), .importData]

    /// Somewhere no link leads.
    private func somewhere(in app: ShownApp) {
        app.store.showCurrent(month: "2026-09")
        app.cover.place.path = [DashboardRoute(category: "Groceries", side: .expenses, month: "2026-09", categoryID: "groceries")]
    }

    private struct Dashboard: Equatable {
        let path: [DashboardRoute], payment: String?, day: DayRoute?, month: String?
        @MainActor init(_ app: ShownApp) {
            let place = app.cover.place
            (path, payment, day, month) = (place.path, place.payment?.id, place.day, app.store.currentMonth?.key)
        }
    }

    /// Where the link leads, with nothing over it but the import's file picker; and once.
    private func expectFollowed(_ link: AresiumURL, in app: ShownApp, line: Int = #line) async throws {
        try await app.wait("\(link) to be followed, line \(line)") {
            app.cover.link == nil && app.rests && app.windows.count == (link == .importData ? 1 : 0)
        }
        let place = app.cover.place
        switch link {
        case .category: #expect(place.path.map(\.category) == ["Groceries"] && place.path.map(\.month) == ["2026-10"])
        case .review(let month): #expect(place.path.isEmpty && app.store.currentMonth?.key == month)
        case .start: #expect(place.path.isEmpty && app.store.currentMonth?.key == "2026-10")
        case .importData:
            let picker = try #require(app.windows.first as? UIDocumentPickerViewController)
            picker.delegate?.documentPickerWasCancelled?(picker)                        // its Cancel
            picker.dismiss(animated: true)
            try await app.wait("the file picker to go") { app.windows.isEmpty }
        }
        app.cover.place.path = [.search]
        try await Task.sleep(for: .milliseconds(300))
        #expect(app.windows.isEmpty && app.cover.place.path == [.search], "once")
    }

    // MARK: windows that hold something

    enum Held: CaseIterable { case nameOverMonth, nameOverDay, category, bank, newCategory }

    /// The bank guide, a page over Settings' first one.
    private func openGuide(in app: ShownApp) async throws {
        app.cover.showsSettings = true
        try await app.tap("Get the file from your bank")
        try await app.wait("the guide") { app.field != nil && app.rests }
    }

    /// What was typed or picked, as the window shows it.
    private func open(_ held: Held, in app: ShownApp) async throws -> () -> Bool {
        somewhere(in: app)
        switch held {
        case .nameOverMonth, .nameOverDay:
            if held == .nameOverDay {
                app.cover.place.path = []
                app.cover.place.day = DayRoute(date: "2026-09-05", side: .expenses)
                try await app.wait("the day's page") { app.windows.count == 1 }
            }
            try await app.tap("REWE Markt GmbH")
            try await app.tap("Rename")
            try await app.type("Corner shop")
            return { app.field?.text == "Corner shop" }
        case .category:
            try await app.hold("REWE Markt GmbH", then: "Change category")
            let isPicked = { app.control("Eating out")?.accessibilityTraits.contains(.selected) == true }
            repeat {                                                                    // until the payment has loaded, a pick goes
                try await app.tap("Eating out")
                try await Task.sleep(for: .milliseconds(300))
            } while !isPicked()
            return isPicked
        case .bank:
            try await openGuide(in: app)
            try await app.type("Fiktivbank Nord")
            return { app.field?.text == "Fiktivbank Nord" }
        case .newCategory:                                                              // a name that makes none waits to be corrected
            app.cover.place.quickSort = QuickSortFlow(store: app.store)
            try await app.tap("New category")
            try await app.type("Cash")
            try await app.tap("Create")
            return {
                app.cover.place.quickSort?.card?.newCategory.name == "Cash"
                    && app.control("There is already a category with this name.") != nil
            }
        }
    }

    @Test(arguments: Held.allCases, links)
    func whatIsTypedOrPickedStaysAndTheLinkComesAfterIt(held: Held, link: AresiumURL) async throws {
        let app = try await ShownApp(chosen: ["groceries", "salary", "eating-out"])
        defer { app.close() }
        let isThere = try await open(held, in: app)
        try await app.wait("what was typed or picked") { app.rests && isThere() }
        let windows = app.windows, dashboard = Dashboard(app)

        app.receive(link)
        try await Task.sleep(for: .milliseconds(400))
        #expect(app.windows == windows, "the window stays")
        #expect(isThere(), "with what is in it")
        #expect(Dashboard(app) == dashboard, "nothing changes under it")
        #expect(app.cover.link == link)

        switch held {
        case .nameOverMonth, .nameOverDay:
            try await app.tap("Save")
            try await app.tap("Only this one")
            try await app.wait("the saved name") { app.store.dashboard?.transactions.contains { $0.place == "Corner shop" } == true }
            #expect(app.cover.link == link && app.windows.first === windows.first, "the page is the person's to close")
            try await app.tap("Done")
            if held == .nameOverDay {
                try await app.wait("the day's page") { app.windows.count == 1 }
                #expect(app.cover.link == link)
                try await app.tap("Done")
            }
        case .category: try await app.tap("Cancel")
        case .bank: app.window.rootViewController?.dismiss(animated: true)              // a swipe down
        case .newCategory:
            try await app.tap("New category")
            try await app.wait("the name to correct") { app.rests && app.field?.text == "Cash" }
            try await app.tap("Cancel")
            try await app.tap("Done")
        }
        try await expectFollowed(link, in: app)
    }

    /// Also for a shared file, which waits for nothing.
    @Test func aSharedFileLeavesWhatIsTyped() async throws {
        let app = try await ShownApp()
        defer { app.close() }
        let isThere = try await open(.nameOverDay, in: app)
        let windows = app.windows, dashboard = Dashboard(app)
        app.cover.makeWay(in: app.store)
        try await Task.sleep(for: .milliseconds(300))
        #expect(app.windows == windows && isThere() && Dashboard(app) == dashboard)
    }

    // MARK: windows that make way

    enum Free: CaseIterable { case settings, day, payment, quickSort }

    private func open(_ window: Free, in app: ShownApp) {
        somewhere(in: app)
        switch window {
        case .settings: app.cover.showsSettings = true
        case .day: app.cover.place.day = DayRoute(date: "2026-09-05", side: .expenses)
        case .payment:
            app.cover.place.payment = app.store.transactions(category: "Groceries", month: "2026-09", side: .expenses).first?.transaction
        case .quickSort: app.cover.place.quickSort = QuickSortFlow(store: app.store)
        }
    }

    @Test(arguments: Free.allCases, [links[0], links[2]])
    func aWindowThatHoldsNothingClosesAndTheLinkIsFollowed(window: Free, link: AresiumURL) async throws {
        let app = try await ShownApp()
        defer { app.close() }
        open(window, in: app)
        try await app.wait("the window") { app.windows.count == 1 && app.rests }
        let dashboard = Dashboard(app)
        app.receive(link)
        while !app.windows.isEmpty, app.windows.first?.isBeingPresented == false, !(app.windows.first is UIDocumentPickerViewController) {
            if app.cover.link != nil { #expect(app.cover.place.path == dashboard.path, "not before it has gone") }
            try await Task.sleep(for: .milliseconds(5))
        }
        try await expectFollowed(link, in: app)
        #expect(!app.cover.showsSettings && app.cover.place.day == nil && app.cover.place.payment == nil && app.cover.place.quickSort == nil)
    }

    /// Settings, with the chooser over them and the card of a layout just tapped: that layout is in use, and where the link leads
    /// isn't replaced by its start screen. Without a link Settings close the same way, under the chooser.
    @Test(arguments: [LayoutChooser.Origin.start, .settings], [links[0], links[2], nil])
    func theChooserGoesWithTheLayoutTakenInUse(origin: LayoutChooser.Origin, link: AresiumURL?) async throws {
        let app = try await ShownApp()
        defer { app.close() }
        if origin == .settings {
            app.cover.showsSettings = true
            try await app.wait("Settings") { app.windows.count == 1 && app.rests }
        }
        app.cover.openChooser(from: origin, hasStart: true)
        let chooser = try #require(app.cover.chooser)
        try await app.wait("the cards") { chooser.standsInRow }
        chooser.move(to: LayoutChooser.place(of: .graph))
        #expect(chooser.leave(with: .graph))
        if let link {
            app.receive(link)
            try await expectFollowed(link, in: app)
        } else {
            app.cover.putInUse(from: chooser, in: app.store)
            app.cover.ended(chooser)
            try await app.wait("the start screen") { app.windows.isEmpty && app.cover.chooser == nil }
        }
        #expect(app.cover.layout.layout == .graph && app.cover.chooser == nil && !app.cover.showsSettings)
    }

    /// "All from" closes the payment's page (over a day's, then that too), and then shows the name's page: what came from outside
    /// wins.
    @Test(arguments: [false, true], [false, true])
    func aLinkWinsOverThePageAWindowOpensAsItCloses(late: Bool, overDay: Bool) async throws {
        let app = try await ShownApp()
        defer { app.close() }
        somewhere(in: app)
        if overDay { app.cover.place.day = DayRoute(date: "2026-09-05", side: .expenses) }
        try await app.tap("REWE Markt GmbH")
        try await app.tap("All from REWE Markt GmbH")
        if late { try await app.wait("the page on its way out") { app.cover.place.day == nil && app.cover.place.payment == nil } }
        app.receive(.category("Groceries"))
        var pages: Set<String> = []
        while app.cover.link != nil || !app.rests {
            pages.formUnion(app.cover.place.path.compactMap(\.name?.title))
            try await Task.sleep(for: .milliseconds(4))
        }
        #expect(pages.isEmpty, "the name's page never showed")
        try await expectFollowed(.category("Groceries"), in: app)
    }

    // MARK: windows on their way

    enum Asked: CaseIterable { case day, payment, paymentOfAName, quickSort }

    /// A window just asked for isn't there for iOS yet, and what waits for the screen (here the category list) must not ask too.
    @Test(arguments: Asked.allCases)
    func nothingElseAsksForTheScreenWhileAWindowIsOnItsWay(asked: Asked) async throws {
        let app = try await ShownApp()
        defer { app.close() }
        somewhere(in: app)
        if asked == .paymentOfAName {
            let key = try #require(app.store.dashboard?.transactions.first { $0.place == "REWE Markt GmbH" }?.nameKey)
            app.cover.place.path = [DashboardRoute(name: PaymentNameRoute(key: key, title: "REWE Markt GmbH"), month: "2026-09")]
        }
        try await app.wait("the row") { app.rests && app.control("60.00") != nil }
        #expect(!app.cover.windows.areOpen)
        switch asked {
        case .day: app.cover.place.day = DayRoute(date: "2026-09-05", side: .expenses)
        case .payment, .paymentOfAName: _ = app.control("60.00")?.accessibilityActivate()
        case .quickSort: app.cover.place.quickSort = QuickSortFlow(store: app.store)
        }
        #expect(app.windows.isEmpty && app.cover.windows.areOpen, "asked for, not there yet")
        app.cover.place.choosesCategories = true
        try await app.wait("the window") { app.windows.count == 1 && app.rests }
        let window = app.windows.first
        app.window.rootViewController?.dismiss(animated: true)
        try await app.wait("the category list") { app.windows.count == 1 && app.windows.first !== window && app.rests }
        #expect(app.cover.place.choosesCategories, "it came second")
        app.window.rootViewController?.dismiss(animated: true)
        try await app.wait("the dashboard") { !app.cover.windows.areOpen }
        #expect(!app.cover.place.choosesCategories)
    }

    /// What a window opens as it closes is there as soon as nothing counts as open any more.
    @Test(arguments: [false, true])
    func aWindowIsOpenUntilItsOwnEndHasRun(overDay: Bool) async throws {
        let app = try await ShownApp()
        defer { app.close() }
        somewhere(in: app)
        if overDay { app.cover.place.day = DayRoute(date: "2026-09-05", side: .expenses) }
        try await app.tap("REWE Markt GmbH")
        try await app.tap("All from REWE Markt GmbH")
        while app.cover.windows.areOpen { await Task.yield() }
        #expect(app.cover.place.path.last?.name?.title == "REWE Markt GmbH")
    }

    /// Its list taken away under it, a payment's page goes and the payment stays chosen: that holds nothing back.
    @Test func aPaymentWhoseListIsGoneHoldsNothingBack() async throws {
        let app = try await ShownApp()
        defer { app.close() }
        somewhere(in: app)
        try await app.tap("REWE Markt GmbH")
        try await app.wait("its page") { app.windows.count == 1 && app.rests }
        app.cover.place.path = []
        try await app.wait("its end") { app.windows.isEmpty && app.rests }
        #expect(app.cover.place.payment != nil)
        app.receive(.importData)
        try await expectFollowed(.importData, in: app)
    }

    enum AskedFirst: CaseIterable { case question, filePicker }

    /// The app asks for a window of its own and the person for the quick sort before that is there. After the app's question
    /// SwiftUI shows the other one too. While the file picker is on its way UIKit refuses the quick sort, and SwiftUI leaves its
    /// value set for good: that holds a link back for a second, not until the app starts anew.
    @Test(arguments: AskedFirst.allCases)
    func aWindowThatNeverComesHoldsNothingBackForGood(first: AskedFirst) async throws {
        let app = try await ShownApp()
        defer { app.close() }
        switch first {
        case .question: app.cover.place.choosesCategories = true
        case .filePicker:
            app.receive(.importData)
            while app.cover.link != nil { await Task.yield() }
        }
        try await Task.sleep(for: .milliseconds(50))
        app.cover.place.quickSort = QuickSortFlow(store: app.store)
        try await app.wait("what came") { !app.windows.isEmpty && app.rests }
        var came = 0
        while !app.windows.isEmpty {
            came += 1
            if let picker = app.windows.first as? UIDocumentPickerViewController { picker.delegate?.documentPickerWasCancelled?(picker) }
            app.window.rootViewController?.dismiss(animated: true)
            try await Task.sleep(for: .milliseconds(900))
        }
        #expect(came == (first == .question ? 2 : 1) && (app.cover.place.quickSort != nil) == (first == .filePicker))

        app.receive(.category("Groceries"))
        try await expectFollowed(.category("Groceries"), in: app)
        app.cover.place.quickSort = nil
        try await Task.sleep(for: .milliseconds(200))
        app.cover.place.quickSort = QuickSortFlow(store: app.store)
        #expect(app.cover.windows.areOpen, "asked for anew, it counts anew")
    }

    enum Refused: CaseIterable { case fileCheck, categories, receipt, filePicker }

    /// Another window comes just as the app asks for one itself, and UIKit refuses that one: its question while a file picker is
    /// on its way, its file picker while a page's window is. It comes once the other is closed, by itself and once, and holds
    /// nothing back after it.
    @Test(arguments: Refused.allCases)
    func whatTheAppAskedForInVainIsAskedForAgain(refused: Refused) async throws {
        let app = try await ShownApp()
        defer { app.close() }
        let screen = try #require(app.window.rootViewController)
        if refused == .filePicker {
            app.cover.place.path = [DashboardRoute(category: "", side: .expenses, month: "2026-10", cash: true)]
            try await app.tap("Add spending")
            app.receive(.importData)
        } else {
            screen.present(UIViewController(), animated: false)                         // until the question waits for its turn
            switch refused {
            case .fileCheck: await app.models.imports.receive([try file(PhoneTest.fixture("unknown-fiktivbank.csv"))])
            case .categories: app.cover.place.choosesCategories = true
            default:
                try await saveReceipt(in: app)
                await app.models.imports.receive([try file([("26.10.2026", "MUSTERMARKT LINDE", "Kartenzahlung", -4_765)])])
            }
            try await app.wait("the question") {
                !app.models.imports.isBusy && (app.models.imports.layoutRequest != nil || app.cover.place.choosesCategories
                    || !app.phone.receiptQuestions.isEmpty)
            }
            screen.dismiss(animated: false)
            screen.present(UIDocumentPickerViewController(forOpeningContentTypes: [.json]), animated: true)
        }
        func picker() -> UIDocumentPickerViewController? { app.windows.first as? UIDocumentPickerViewController }
        try await app.wait("the other window") { app.windows.count == 1 && app.rests }
        #expect((picker() == nil) == (refused == .filePicker) && app.cover.link == nil)
        screen.dismiss(animated: true)
        try await app.wait("its end") { app.windows.isEmpty }
        try await app.wait("what the app asked for") { app.windows.count == 1 && app.rests }
        #expect((picker() != nil) == (refused == .filePicker))
        switch refused {
        case .fileCheck: try await app.tap("Cancel")
        case .categories: try await app.tap("Done")
        case .receipt: try await app.tap("Later")
        case .filePicker:
            picker()?.delegate?.documentPickerWasCancelled?(try #require(picker()))
            screen.dismiss(animated: true)
        }
        try await app.wait("its end") { app.windows.isEmpty }
        try await Task.sleep(for: .milliseconds(1_500))
        #expect(app.windows.isEmpty && app.models.imports.layoutRequest == nil && app.phone.receiptQuestions.isEmpty, "once")
        app.receive(.category("Groceries"))
        try await expectFollowed(.category("Groceries"), in: app)
    }

    /// The file picker takes seconds at times: without another window in between, it is on its way.
    @Test func whatIsOnlySlowIsNotAskedForAgain() async throws {
        let cover = DashboardCover(layout: LayoutChoice(.numbers))
        var again = 0
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        let screen = UIHostingController(rootView: Color.clear.readsWindows(cover.windows)
            .asksForWindow({ ["slow"] }, again: { again += 1 }).environment(\.dashboardCover, cover))
        window.rootViewController = screen
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await Task.sleep(for: .milliseconds(100))
        #expect(cover.windows.areOpen)
        try await Task.sleep(for: .milliseconds(1_100))
        #expect(!cover.windows.areOpen && !cover.windows.askAgain() && again == 0)

        screen.present(UIViewController(), animated: false)
        #expect(cover.windows.areOpen)
        await withCheckedContinuation { done in screen.dismiss(animated: false) { done.resume() } }
        #expect(cover.windows.areOpen, "the way is clear: it may still come")
        try await Task.sleep(for: .milliseconds(1_100))
        #expect(!cover.windows.areOpen && cover.windows.askAgain() && !cover.windows.askAgain() && again == 1)
    }

    // MARK: the slot

    @Test func theNewestLinkWins() async throws {
        let app = try await ShownApp()
        defer { app.close() }
        _ = try await open(.bank, in: app)
        app.receive(.importData)
        app.receive(.review("2026-08"))
        app.receive(.category("Groceries"))
        app.window.rootViewController?.dismiss(animated: true)
        try await expectFollowed(.category("Groceries"), in: app)
    }

    /// A category's newest month, not its months: the link waits for the first dashboard. And for the lock.
    @Test(arguments: [nil, "123456"], [links[0], links[2]])
    func aColdStartWithALink(code: String?, link: AresiumURL) async throws {
        let app = try await ShownApp(opened: false, code: code)
        defer { app.close() }
        app.receive(link)
        try await app.open()
        if let code {
            #expect(app.lock.isLocked)
            try await Task.sleep(for: .milliseconds(200))
            #expect(app.cover.link != nil && app.cover.place.path.isEmpty, "behind the lock")
            #expect(await app.lock.enterCode(code) == .right)
        }
        try await expectFollowed(link, in: app)
    }

    @Test func theTourEmptiesTheSlot() async throws {
        let app = try await ShownApp()
        defer { app.close() }
        try await openGuide(in: app)
        app.receive(.category("Groceries"))
        try await Task.sleep(for: .milliseconds(200))
        #expect(app.cover.link != nil && app.cover.showsSettings)
        try await app.goBack()
        try await app.tap("Tour of Aresium")
        try await app.tap("End tour")
        try await Task.sleep(for: .milliseconds(300))
        #expect(app.cover.link == nil && app.cover.place.path.isEmpty && app.windows.isEmpty)
    }

    @Test func deletedDataEmptiesTheSlot() async throws {
        let app = try await ShownApp()
        defer { app.close() }
        _ = try await open(.bank, in: app)
        app.receive(.review("2026-08"))
        try await app.models.holder.deleteLocalData()
        try await app.wait("the empty store") { app.store.dashboard != nil && app.windows.isEmpty && app.rests }
        try await Task.sleep(for: .milliseconds(200))
        #expect(app.cover.link == nil)
        _ = try await app.models.holder.phone?.importFiles([PhoneTest.vrBank(ShownApp.payments)])
        await app.store.reloadAfterImport()
        #expect(app.store.currentMonth?.key == "2026-10", "not the month of the link")
    }

    // MARK: the windows the app opens by itself

    private func file(_ rows: [(String, String, String, Int)]) throws -> URL { try file(PhoneTest.vrBank(rows)) }

    private func file(_ file: ImportFile) throws -> URL {
        let url = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).csv")
        try file.data.write(to: url)
        return url
    }

    /// One of €27.65 that waits for its payment.
    private func saveReceipt(in app: ShownApp) async throws {
        _ = try await app.phone.saveReceipt(ReceiptDraft(date: "2026-10-26", time: "14:31", shop: "MUSTERMARKT LINDE", total: 27.65,
                                                         currency: "EUR", method: .card, category: "groceries", categorySource: .starter,
                                                         rows: ["MUSTERMARKT LINDE", "SUMME EUR 27.65"], from: "text"))
    }

    /// The categories wait under Settings, and so does an import link: the file picker comes first, then the categories.
    @Test func thePromptThatWaitsAndAnImportLinkDontBlockEachOther() async throws {
        let app = try await ShownApp(chosen: [])
        defer { app.close() }
        try await openGuide(in: app)
        await app.models.imports.receive([try file([("07.10.2026", "Kiosk Fiktiv", "Zeitung", -300)])])
        try await app.wait("the import") { app.models.imports.asksForCategories }
        app.receive(.importData)
        try await Task.sleep(for: .milliseconds(300))
        #expect(app.windows.count == 1 && app.cover.showsSettings)

        app.window.rootViewController?.dismiss(animated: true)
        try await app.wait("the file picker") { app.windows.first is UIDocumentPickerViewController && app.rests }
        #expect(app.windows.count == 1 && app.cover.link == nil)
        let picker = try #require(app.windows.first as? UIDocumentPickerViewController)
        picker.delegate?.documentPickerWasCancelled?(picker)
        picker.dismiss(animated: true)
        try await app.tap("Done")                                                       // the categories'
        try await app.tap("Not now")
        try await app.wait("the dashboard") { app.windows.isEmpty }
        #expect(!app.models.imports.asksForCategories)
    }

    /// One that is open stays until it is answered, for a link and for a shared file's import.
    @Test func aQuestionThatIsOpenStaysUntilItIsAnswered() async throws {
        let app = try await ShownApp()
        defer { app.close() }
        try await saveReceipt(in: app)
        let twice = ["26.10.2026", "27.10.2026"].map { ($0, "MUSTERMARKT LINDE", "Kartenzahlung", -2_765) }
        await app.models.imports.receive([try file(twice)])
        try await app.wait("the receipt's question") { app.windows.count == 1 && app.rests }
        let question = app.windows
        app.receive(.importData)
        await app.models.imports.receive([try file([("28.10.2026", "Kiosk Fiktiv", "Zeitung", -300)])], source: .shared)
        #expect(app.models.imports.isBusy)
        await app.models.imports.pendingImportsFinished()
        try await Task.sleep(for: .milliseconds(200))
        #expect(app.windows == question && app.cover.link == .importData && !app.phone.receiptQuestions.isEmpty)
        app.window.rootViewController?.dismiss(animated: true)
        try await expectFollowed(.importData, in: app)
    }

    @Test(arguments: [true, false])
    func anImportQuestionShowsTheRefusalInItsSheetOrBanner(hasAnother: Bool) async throws {
        let app = try await ShownApp()
        defer { app.close() }
        try await saveReceipt(in: app)
        let rows = hasAnother
            ? ["27.10.2026", "28.10.2026"].map { ($0, "MUSTERMARKT LINDE", "Kartenzahlung", -2765) }
            : [("26.10.2026", "MUSTERMARKT LINDE", "Kartenzahlung", -4765)]
        _ = try await app.phone.importFiles([PhoneTest.vrBank(rows)])
        let question = try #require(app.phone.receiptQuestions.first)
        let taken = try #require(question.options.first?.id)
        try await app.wait("the receipt's question") { app.windows.count == 1 && app.rests }
        let window = app.windows
        let receipt = question.receipt
        let other = LedgerReceipt(id: "other-receipt", date: receipt.date, time: receipt.time, shop: receipt.shop, total: receipt.total,
                                  currency: receipt.currency, euroAmount: nil, method: .card, category: receipt.category,
                                  categorySource: receipt.categorySource, rows: [], from: "text", paymentID: nil, created: .now)
        try await app.phone.ledger.addReceipt(other)
        try await app.phone.join(receipt: other, to: taken)

        try await app.tap(hasAnother ? "27 Oct 2026" : "47.65")
        if hasAnother {
            try await app.wait("the refusal in the same question") {
                app.control("That payment belongs to another receipt now. Choose another one.") != nil
            }
            #expect(app.windows == window)
            let next = try #require(app.phone.receiptQuestions.first)
            #expect(next.options.map(\.id) == question.options.dropFirst().map(\.id))
            try await app.tap("28 Oct 2026")
            try await app.wait("the question closes") { app.windows.isEmpty && app.rests }
            #expect(try await app.phone.receipt(question.id)?.paymentID == next.options.first?.id)
        } else {
            try await app.wait("the refusal in the banner") {
                app.windows.isEmpty && app.models.imports.banner?.notice == "That payment belongs to another receipt now. Nothing was joined."
            }
            #expect(try await app.phone.receipt(question.id)?.state == .waiting)
        }
    }

    @Test func anErrorAfterAnAnswerKeepsTheQuestionOpenAndShowsTheError() async throws {
        let app = try await ShownApp()
        defer { app.close() }
        try await saveReceipt(in: app)
        _ = try await app.phone.importFiles([PhoneTest.vrBank([("26.10.2026", "MUSTERMARKT LINDE", "Kartenzahlung", -4765)])])
        try await app.wait("the receipt's question") { app.windows.count == 1 && app.rests }
        let window = app.windows
        let question = try #require(app.phone.receiptQuestions.first)
        app.phone.beforeWork = { work in
            if work == .refreshReceiptAnswer { throw LedgerError.notFound }
        }

        try await app.tap("47.65")
        try await app.wait("the error in the question") {
            app.control(LedgerError.notFound.localizedDescription) != nil
        }
        #expect(app.windows == window && app.phone.receiptQuestions == [question])
        #expect(try await app.phone.receipt(question.id)?.state == .joined)
        app.phone.beforeWork = nil
        try await app.tap("47.65")
        try await app.wait("the successfully answered question closes") { app.windows.isEmpty && app.rests }
        #expect(app.phone.receiptQuestions.isEmpty)
    }

    /// But it closes by itself once an import has answered it.
    @Test func aQuestionThatAnImportAnswersCloses() async throws {
        let app = try await ShownApp()
        defer { app.close() }
        try await saveReceipt(in: app)
        await app.models.imports.receive([try file([("26.10.2026", "MUSTERMARKT LINDE", "Kartenzahlung", -4_765)])])
        try await app.wait("the receipt's question") { app.windows.count == 1 && app.rests }
        await app.models.imports.receive([try file([("27.10.2026", "MUSTERMARKT LINDE", "Kartenzahlung", -2_765)])], source: .shared)
        await app.models.imports.pendingImportsFinished()
        try await app.wait("the question to go") { app.windows.isEmpty && app.rests }
        try await Task.sleep(for: .milliseconds(200))
        #expect(app.windows.isEmpty && app.phone.receiptQuestions.isEmpty)
        #expect(try await app.phone.receipts().map(\.state) == [.joined])
    }
}
