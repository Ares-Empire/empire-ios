import Foundation
import Testing
@testable import Aresium

/// The chooser of the layouts as `DashboardCover` holds it, by itself and when something from outside comes (brief 390; with the
/// app's real windows: `CoverSheetTests`). Made-up payments.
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
    private func end(_ chooser: LayoutChooser, in cover: DashboardCover, _ store: DashboardStore) {
        cover.putInUse(from: chooser, in: store)
        cover.ended(chooser)
    }

    // MARK: the chooser by itself

    @Test func theLayoutTakenIsInUseOnceItsCardFillsTheScreen() async throws {
        let store = try await store(), cover = DashboardCover(layout: LayoutChoice(.numbers))
        store.showCurrent(month: "2026-08")
        cover.startScroll[.expenses] = 200
        let chooser = try growing(.graph, in: cover)
        #expect(cover.layout.layout == .numbers && store.currentMonth?.key == "2026-08", "not while it grows")
        cover.putInUse(from: chooser, in: store)
        #expect(cover.layout.layout == .graph && cover.chooser === chooser, "under it")
        #expect(store.currentMonth?.key == "2026-10" && cover.startScroll[.expenses] == 0, "the start screen as it opens")
        cover.ended(chooser)
        #expect(cover.chooser == nil)
    }

    @Test func cancelKeepsEverything() async throws {
        let store = try await store(), cover = DashboardCover(layout: LayoutChoice(.categories))
        cover.place = DashboardPlace(current: false, side: .income)
        cover.showsSettings = true
        cover.openChooser(from: .settings, hasStart: true)
        let chooser = try #require(cover.chooser)
        chooser.begin()
        #expect(chooser.leave())
        end(chooser, in: cover, store)
        #expect(cover.layout.layout == .categories && cover.chooser == nil)
        #expect(cover.showsSettings && !cover.place.current && cover.place.side == .income)
    }

    // MARK: something from outside while a card grows

    /// The month of the review isn't replaced by the start screen of the layout, which its card still grows into.
    @Test func aLinkWhileTheCardGrowsWinsOverItsStartScreen() async throws {
        let store = try await store(), cover = DashboardCover(layout: LayoutChoice(.graph))
        let chooser = try growing(.numbers, in: cover)
        cover.receive(.review("2026-09"), in: store)
        #expect(cover.layout.layout == .numbers, "the layout tapped is in use")
        await waitForViewState { cover.chooser == nil }
        #expect(cover.follow(in: store) == .review("2026-09") && cover.follow(in: store) == nil)
        end(chooser, in: cover, store)
        #expect(cover.layout.layout == .numbers && store.currentMonth?.key == "2026-09")
    }

    /// A second chooser, opened while the first one's motion still runs out, is not touched by it.
    @Test func anOldChoosersEndLeavesANewerOneAlone() async throws {
        let store = try await store(), cover = DashboardCover(layout: LayoutChoice(.numbers))
        let old = try growing(.graph, in: cover)
        cover.receive(.start, in: store)
        await waitForViewState { cover.chooser == nil }
        let newer = try growing(.categories, in: cover)
        #expect(newer !== old)
        end(old, in: cover, store)
        #expect(cover.chooser === newer && cover.layout.layout == .graph)
        end(newer, in: cover, store)
        #expect(cover.chooser == nil && cover.layout.layout == .categories)

        // Also one that went without a link: the data was deleted.
        let gone = try growing(.numbers, in: cover)
        cover.closeAll()
        cover.openChooser(from: .start, hasStart: true)
        end(gone, in: cover, store)
        #expect(cover.chooser != nil && cover.layout.layout == .categories)
    }

    /// Led away from, a chooser takes nothing more, also one that is only just opening.
    @Test func aChooserLedAwayFromTakesNothing() async throws {
        let store = try await store(), cover = DashboardCover(layout: LayoutChoice(.numbers))
        cover.openChooser(from: .start, hasStart: true)
        let chooser = try #require(cover.chooser)
        cover.receive(.start, in: store)
        chooser.begin()
        #expect(chooser.phase == .leaving && !chooser.leave(with: .graph))
        await waitForViewState { cover.chooser == nil }
        #expect(cover.layout.layout == .numbers)
    }
}
