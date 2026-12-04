import Foundation
import Testing
@testable import Aresium

/// What lies over the dashboard makes way for a widget's link, a message's tap and a shared file (brief 390): the chooser with
/// a layout just taken in it, Settings, the quick sort and a day's page. Made-up payments.
@MainActor
struct DashboardCoverTests {
    private func store() async throws -> DashboardStore {
        let phone = try await PhoneTest.backend(chosen: ["groceries", "salary"])
        _ = try await phone.importFiles([PhoneTest.vrBank([("01.08.2026", "Fiktiv Werke GmbH", "Gehalt", 200_000),
                                                           ("05.09.2026", "REWE Markt GmbH", "REWE", -6_000),
                                                           ("05.10.2026", "REWE Markt GmbH", "REWE", -7_000),
                                                           ("06.10.2026", "Fiktiver Verein", "Beitrag", -1_000)])])
        let store = DashboardStore(phone: phone)
        await store.reload()
        return store
    }

    /// The chooser as a tap on the card of `layout` leaves it: the card grows, the layout isn't in use yet.
    private func growing(_ layout: DashboardLayout, in cover: DashboardCover,
                         from origin: LayoutChooser.Origin = .start) throws -> LayoutChooser {
        cover.openChooser(from: origin, hasStart: true)
        let chooser = try #require(cover.chooser)
        chooser.begin()
        chooser.move(to: LayoutChooser.place(of: layout))
        #expect(chooser.leave(with: layout))
        return chooser
    }

    /// The card's motion is over, and two frames later the chooser goes.
    private func end(_ chooser: LayoutChooser, in cover: DashboardCover, _ place: inout DashboardPlace, _ store: DashboardStore) {
        cover.putInUse(from: chooser, place: &place, in: store)
        cover.ended(chooser)
    }

    // MARK: the chooser by itself

    @Test func theLayoutTakenIsInUseOnceItsCardFillsTheScreen() async throws {
        let store = try await store(), cover = DashboardCover(layout: LayoutChoice(.numbers))
        var place = DashboardPlace()
        store.showCurrent(month: "2026-08")
        cover.startScroll[.expenses] = 200
        let chooser = try growing(.graph, in: cover)
        #expect(cover.layout.layout == .numbers && store.currentMonth?.key == "2026-08", "not while it grows")
        cover.putInUse(from: chooser, place: &place, in: store)
        #expect(cover.layout.layout == .graph && cover.chooser === chooser, "under it")
        #expect(store.currentMonth?.key == "2026-10" && cover.startScroll[.expenses] == 0, "the start screen as it opens")
        cover.ended(chooser)
        #expect(cover.chooser == nil)
    }

    @Test func cancelKeepsEverything() async throws {
        let store = try await store(), cover = DashboardCover(layout: LayoutChoice(.categories))
        var place = DashboardPlace(current: false, side: .income)
        cover.showsSettings = true
        cover.settingsAppeared()
        cover.openChooser(from: .settings, hasStart: true)
        let chooser = try #require(cover.chooser)
        chooser.begin()
        #expect(chooser.leave())
        end(chooser, in: cover, &place, store)
        #expect(cover.layout.layout == .categories && cover.chooser == nil)
        #expect(cover.showsSettings && !place.current && place.side == .income)
    }

    /// Opened from Settings, a layout put in use closes them under the chooser, which goes only when they have.
    @Test func settingsCloseUnderTheChooser() async throws {
        let store = try await store(), cover = DashboardCover(layout: LayoutChoice(.numbers))
        var place = DashboardPlace()
        cover.showsSettings = true
        cover.settingsAppeared()
        let chooser = try growing(.categories, in: cover, from: .settings)
        end(chooser, in: cover, &place, store)
        #expect(cover.showsSettings && cover.chooser === chooser, "not in the update that changes the start screen")
        await waitForViewState { !cover.showsSettings }
        cover.ended(chooser)
        #expect(cover.chooser === chooser, "Settings still stand under it")
        cover.settingsGone()
        #expect(cover.chooser == nil)
    }

    // MARK: something from outside while a card grows

    @Test(arguments: [LayoutChooser.Origin.start, .settings])
    func aLinkWhileTheCardGrowsWinsOverItsStartScreen(origin: LayoutChooser.Origin) async throws {
        let store = try await store(), cover = DashboardCover(layout: LayoutChoice(.numbers))
        var place = DashboardPlace()
        if origin == .settings {
            cover.showsSettings = true
            cover.settingsAppeared()
        }
        let chooser = try growing(.graph, in: cover, from: origin)

        cover.follow(.category("Groceries"), place: &place, in: store)
        #expect(cover.layout.layout == .graph, "the layout tapped is in use")
        #expect(place.path.map(\.category) == ["Groceries"])
        if origin == .settings {
            #expect(cover.chooser === chooser, "over Settings until they are gone")
            await waitForViewState { !cover.showsSettings }
            #expect(cover.chooser === chooser)
            cover.settingsGone()
        }
        #expect(cover.chooser == nil)

        // The motion ends after all.
        end(chooser, in: cover, &place, store)
        #expect(cover.layout.layout == .graph && place.path.map(\.category) == ["Groceries"])
        #expect(store.currentChoice == .newest, "the widget's month")
    }

    @Test func aReviewsMonthStaysTooWhenTheCardsMotionEnds() async throws {
        let store = try await store(), cover = DashboardCover(layout: LayoutChoice(.graph))
        var place = DashboardPlace()
        let chooser = try growing(.numbers, in: cover)
        cover.follow(.review("2026-09"), place: &place, in: store)
        end(chooser, in: cover, &place, store)
        #expect(cover.layout.layout == .numbers && store.currentMonth?.key == "2026-09")
    }

    /// A second chooser, opened while the first one's motion still runs out, is not touched by it.
    @Test func anOldChoosersEndLeavesANewerOneAlone() async throws {
        let store = try await store(), cover = DashboardCover(layout: LayoutChoice(.numbers))
        var place = DashboardPlace()
        let old = try growing(.graph, in: cover)
        cover.follow(.start, place: &place, in: store)
        let newer = try growing(.categories, in: cover)
        #expect(newer !== old)
        end(old, in: cover, &place, store)
        #expect(cover.chooser === newer && cover.layout.layout == .graph)
        end(newer, in: cover, &place, store)
        #expect(cover.chooser == nil && cover.layout.layout == .categories)

        // Also one that went without a link: the data was deleted.
        let gone = try growing(.numbers, in: cover)
        cover.closeAll()
        cover.openChooser(from: .start, hasStart: true)
        end(gone, in: cover, &place, store)
        #expect(cover.chooser != nil && cover.layout.layout == .categories)
    }

    /// Led away from, a chooser takes nothing more, also one that is only just opening.
    @Test func aChooserLedAwayFromTakesNothing() async throws {
        let store = try await store(), cover = DashboardCover(layout: LayoutChoice(.numbers))
        var place = DashboardPlace()
        cover.showsSettings = true
        cover.settingsAppeared()
        cover.openChooser(from: .settings, hasStart: true)
        let chooser = try #require(cover.chooser)
        cover.follow(.start, place: &place, in: store)
        chooser.begin()
        #expect(cover.chooser === chooser && chooser.phase == .leaving && !chooser.leave(with: .graph))
        cover.settingsGone()
        #expect(cover.chooser == nil && cover.layout.layout == .numbers)
    }

    // MARK: the sheets

    @Test(arguments: [AresiumURL.start, .review("2026-09"), .category("Groceries"), .importData])
    func everyLinkClosesTheSheetsOverTheDashboard(link: AresiumURL) async throws {
        let store = try await store(), cover = DashboardCover(layout: LayoutChoice(.numbers))
        var place = DashboardPlace()
        cover.showsSettings = true
        cover.follow(link, place: &place, in: store)
        #expect(!cover.showsSettings)

        place.quickSort = QuickSortFlow(store: store)
        place.day = DayRoute(date: "2026-10-05", side: .expenses)
        cover.follow(link, place: &place, in: store)
        #expect(place.quickSort == nil && place.day == nil)
    }

    /// The file picker comes when no window is left, whichever it was: iOS opens none while another still closes.
    /// (`CoverSheetTests`: with real ones.)
    @Test func aWindowWaitsUntilNoOtherIsLeft() async throws {
        let store = try await store(), cover = DashboardCover(layout: LayoutChoice(.numbers))
        var place = DashboardPlace(), opened = 0, covered = false
        cover.isCovered = { covered }
        cover.whenClear { opened += 1 }
        #expect(opened == 1, "at once over the dashboard")

        covered = true
        cover.showsSettings = true
        cover.follow(.importData, place: &place, in: store)
        cover.whenClear { opened += 1 }
        cover.whenClear { opened += 1 }
        try await Task.sleep(for: .milliseconds(200))
        #expect(opened == 1 && !cover.showsSettings, "closed, and still on their way")
        covered = false
        await waitForViewState { opened > 1 }
        #expect(opened == 3, "everything that waited")
        try await Task.sleep(for: .milliseconds(200))
        #expect(opened == 3, "once")

        covered = true
        cover.whenClear { opened += 1 }
        cover.closeAll()
        covered = false
        try await Task.sleep(for: .milliseconds(200))
        #expect(opened == 3, "not over a store that was deleted")
    }

    /// What is being typed is not thrown away for a link: that window stays as it is, over what was led to.
    @Test func whatIsBeingTypedStays() async throws {
        let store = try await store(), cover = DashboardCover(layout: LayoutChoice(.numbers))
        var place = DashboardPlace(), opened = 0
        let flow = QuickSortFlow(store: store)
        let card = try #require(flow.card, "a payment of the made-up club is not sorted")
        place.quickSort = flow
        card.newCategory.begin()
        cover.follow(.review("2026-09"), place: &place, in: store)
        #expect(place.quickSort === flow && store.currentMonth?.key == "2026-09")
        card.newCategory.reset()
        cover.follow(.start, place: &place, in: store)
        #expect(place.quickSort == nil)

        cover.showsSettings = true
        cover.settingsAppeared()
        cover.holdsMessage = true
        cover.follow(.importData, place: &place, in: store)
        #expect(cover.showsSettings)
        cover.holdsMessage = false
        cover.follow(.importData, place: &place, in: store)
        #expect(!cover.showsSettings)
    }

    /// A payment's page goes with its list, so that a list the link opens doesn't show it again.
    @Test func aPaymentsPageStaysBehindWithItsList() async throws {
        let store = try await store(), cover = DashboardCover(layout: LayoutChoice(.numbers))
        let payment = try #require(store.transactions(category: "Groceries", month: "2026-09", side: .expenses).first).transaction
        for link in [AresiumURL.start, .review("2026-09"), .category("Groceries")] {
            var place = DashboardPlace()
            place.path = [DashboardRoute(category: "Groceries", side: .expenses, month: "2026-09")]
            place.payment = payment
            cover.follow(link, place: &place, in: store)
            #expect(place.payment == nil)
        }
    }
}
