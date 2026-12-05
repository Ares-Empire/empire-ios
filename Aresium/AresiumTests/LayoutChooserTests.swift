import SwiftUI
import Testing
import UIKit
@testable import Aresium

/// Brief 390, the chooser: where its cards stand, how its scroll view lays them out (brief 392), what is put in use, and what
/// its cards show. Made-up payments.
@MainActor
struct LayoutChooserTests {
    /// An iPhone 17, with the room the chooser's words leave.
    private let row = CardRow(screen: CGSize(width: 402, height: 874), top: 62, bottom: 34,
                              room: CGRect(x: 0, y: 145, width: 402, height: 500))

    // MARK: where the cards stand

    @Test func openedFromTheStartScreenItsCardIsTheScreen() {
        for index in 0..<CardRow.count {
            let pose = row.pose(index, position: CGFloat(index), zoom: 0)
            #expect(pose.center == CGPoint(x: 201, y: 437) && pose.scale == 1 && pose.radius == 0)
            #expect(pose.cut == CardRow.Cut(top: 0, bottom: 0))
        }
        #expect(row.pose(1, position: 0, zoom: 0).center.x > 402 + 201, "the next one waits beside the screen")
        #expect(row.pose(0, position: 1, zoom: 0).center.x < -201)
    }

    @Test func inTheRowTheMiddleCardFillsItsRoomAndTheNextOneShows() {
        let middle = row.pose(1, position: 1, zoom: 1), next = row.pose(2, position: 1, zoom: 1)
        #expect(abs(middle.center.x - 201) < 0.001 && abs(middle.center.y - 395) < 0.001)
        #expect(middle.cut == CardRow.Cut(top: 62, bottom: 34), "without the strips of the status bar and the home indicator")
        #expect(row.card.height <= 500.001 && row.card.width < 260)
        #expect(abs(next.center.x - middle.center.x - row.card.width - CardRow.gap) < 0.001)
        #expect(next.center.x - row.card.width / 2 < 402 - 30, "enough of it to see that there is more")
    }

    /// At the accessibility sizes the words leave little room: the card gets smaller, never out of shape.
    @Test func inLittleRoomTheCardsAreSmaller() {
        let small = CardRow(screen: row.screen, top: 62, bottom: 34, room: CGRect(x: 0, y: 145, width: 402, height: 260))
        #expect(abs(small.card.height - 260) < 0.001)
        #expect(abs(small.card.width / small.card.height - row.card.width / row.card.height) < 0.001)
        let large = CardRow(screen: row.screen, top: 62, bottom: 34, room: CGRect(x: 0, y: 100, width: 402, height: 700))
        #expect(large.scale == CardRow.largest)
    }

    /// Growing, a card moves and shrinks all the way without turning back.
    @Test func growingGoesOneWay() {
        let steps = stride(from: 0.0, through: 1.0, by: 0.05).map { row.pose(1, position: 1, zoom: $0) }
        for (near, far) in zip(steps, steps.dropFirst()) {
            #expect(far.scale < near.scale && far.cut.top > near.cut.top && far.center.y < near.center.y)
            #expect(far.radius >= near.radius)
        }
    }

    // MARK: the scroll view (brief 392)

    /// The scroll view's offset and the row's place are one: at a card's offset that card stands in the middle.
    @Test func theScrollViewsOffsetIsTheRowsPlace() {
        for position in [0, 0.3, 1, 1.5, 2, -0.2, 2.4] as [CGFloat] {
            #expect(abs(row.position(at: row.offset(at: position)) - position) < 0.000_1)
        }
        #expect(abs(row.offset(at: 0) + row.margin) < 0.001, "the first card stands in the middle with the margin before it")
        #expect(abs(row.offset(at: 1) - row.offset(at: 0) - row.pitch) < 0.001, "a card's width and a gap are a card")
        for index in 0..<CardRow.count {
            // A card's frame in the content (which starts after the margin), less the offset, is where it is on the screen.
            let left = CGFloat(index) * row.pitch - row.offset(at: CGFloat(index))
            #expect(abs(left + row.card.width / 2 - 201) < 0.001)
        }
        #expect(abs(2 * row.margin + row.card.width - 402) < 0.001)
    }

    /// The scroll view lays each card out in its frame, and the start screen lies in it as the row's pose says.
    @Test func aCardInItsFrameIsWhereTheRowPutsIt() {
        for index in 0..<CardRow.count {
            for position in [0, 0.4, 1, 2] as [CGFloat] {
                let frame = CGPoint(x: CGFloat(index) * row.pitch - row.offset(at: position), y: row.scrollFrame.minY)
                let laidOut = row.placing(row.inCard).concatenating(CGAffineTransform(translationX: frame.x, y: frame.y))
                expectSame(laidOut, row.placing(row.pose(index, position: position, zoom: 1)))
            }
        }
        #expect(row.inCard.cut == row.pose(0, position: 0, zoom: 1).cut)
        #expect(abs(row.scrollFrame.midY - 395) < 0.001 && row.scrollFrame.width == 402 && row.scrollFrame.height == row.card.height)
    }

    /// Opening and leaving scale the whole row: at any zoom it is the row at 1, scaled about the middle and moved up or down,
    /// with only each card's cut and corners changed. So the card in use is the start screen at 0. Leaving, the row drifts
    /// from where its scroll view stands, as if that had moved on.
    @Test func theZoomScalesTheWholeRow() {
        for zoom in stride(from: 0.0, through: 1.0, by: 0.125) {
            for index in 0..<CardRow.count {
                for position in [0, 0.6, 1, 2] as [CGFloat] {
                    for drift in [0, 0.4, -1.3] as [CGFloat] {
                        let laidOut = row.placing(row.pose(index, position: position, zoom: 1))
                        let pose = row.pose(index, position: position + drift, zoom: zoom)
                        expectSame(laidOut.concatenating(row.lift(zoom: zoom, drift: drift)), row.placing(pose))
                        #expect(pose.cut == row.cut(zoom: zoom) && pose.radius == row.radius(zoom: zoom))
                    }
                }
            }
        }
        #expect(row.lift(zoom: 1).isIdentity)
        expectSame(row.placing(row.pose(1, position: 1, zoom: 0)), .identity)
    }

    /// Cancel after a swipe, or "Use" while the row still glides: the drift brings that card to the middle, from where the
    /// scroll view stands or, while it moves, from where its glide ends.
    @Test func leavingDriftsToTheCardLeftFor() {
        let chooser = LayoutChooser(origin: .start, inUse: .numbers)
        chooser.move(to: 1.3)
        #expect(abs(chooser.drift(to: .numbers, resting: 2) + 1.3) < 0.000_1, "standing, from where it stands")
        #expect(abs(chooser.drift(to: .graph, resting: nil) - 0.7) < 0.000_1)
        chooser.scrolling = true
        #expect(abs(chooser.drift(to: .numbers, resting: 0.9998) + 0.9998) < 0.000_1, "gliding, from where the glide ends")
        #expect(abs(chooser.drift(to: .graph, resting: nil) - 0.7) < 0.000_1, "without a card it goes to, from where it is")
        #expect(chooser.drift == 0, "only while it leaves")
    }

    /// UIKit leaves the scroll view on whole pixels: on a 3x screen the first card rests at an offset of -71.667, not -71.757,
    /// which the simulator reported as the position 0.000_325_5 (brief 392). Leaving mid-glide drifts from there.
    @Test func itRestsOnWholePixels() {
        for card in 0..<CardRow.count {
            let resting = row.resting(at: CGFloat(card), pixels: 3), pixel = row.offset(at: resting) * 3
            #expect(abs(pixel - pixel.rounded()) < 0.001 && abs(resting - CGFloat(card)) * row.pitch <= 1.0 / 6 + 0.001)
        }
        // With the largest cards, as the simulator's iPhone (402 points wide) had them.
        let largest = CardRow(screen: row.screen, top: 62, bottom: 34, room: CGRect(x: 0, y: 100, width: 402, height: 700))
        #expect(largest.scale == CardRow.largest && abs(largest.resting(at: 0, pixels: 3) - 0.000_325_5) < 0.000_001)
    }

    /// The scroll view and the cards in it are drawn from whole pixels; a card's start screen is drawn back by what its frame
    /// lost to them, so that grown into the screen it doesn't shift when the screen itself takes over.
    @Test func aCardIsDrawnBackFromWholePixels() {
        for index in 0..<CardRow.count {
            let back = row.unrounded(index, pixels: 3)
            let x = (CGFloat(index) * row.pitch - back.width) * 3, y = (row.scrollFrame.minY - back.height) * 3
            #expect(abs(x - x.rounded()) < 0.001 && abs(y - y.rounded()) < 0.001, "where the frame is drawn")
            #expect(abs(back.width) <= 1.0 / 6 + 0.001 && abs(back.height) <= 1.0 / 6 + 0.001, "half a pixel at most")
        }
        #expect(row.unrounded(0, pixels: 3).width == 0)
    }

    private func expectSame(_ one: CGAffineTransform, _ other: CGAffineTransform,
                            sourceLocation: SourceLocation = #_sourceLocation) {
        let pairs = [(one.a, other.a), (one.b, other.b), (one.c, other.c), (one.d, other.d), (one.tx, other.tx), (one.ty, other.ty)]
        #expect(pairs.allSatisfy { abs($0 - $1) < 0.001 }, "\(one) is not \(other)", sourceLocation: sourceLocation)
    }

    // MARK: choosing

    @Test(arguments: DashboardLayout.allCases)
    func itOpensOnTheOneInUse(layout: DashboardLayout) {
        let chooser = LayoutChooser(origin: .start, inUse: layout)
        #expect(chooser.middle == layout && !chooser.changes)
        #expect(chooser.position == LayoutChooser.place(of: layout) && chooser.phase == .preparing)
    }

    @Test func theMiddleFollowsTheRow() {
        let chooser = LayoutChooser(origin: .start, inUse: .numbers)
        chooser.move(to: 0.4)
        #expect(chooser.middle == .numbers && !chooser.changes)
        chooser.move(to: 0.6)
        #expect(chooser.middle == .categories && chooser.changes)
        chooser.move(to: 2.2)
        #expect(chooser.middle == .graph)
        chooser.move(to: -0.3)
        #expect(chooser.middle == .numbers)
        #expect(chooser.inUse == .numbers, "moving it puts nothing in use")
    }

    @Test func itIsLeftOnce() {
        let chooser = LayoutChooser(origin: .settings, inUse: .graph)
        #expect(!chooser.leave(), "not before it is seen")
        chooser.begin()
        chooser.stand()
        #expect(chooser.phase == .choosing && chooser.standsInRow)
        #expect(chooser.leave(with: .numbers) && !chooser.leave(with: .categories) && !chooser.standsInRow)
        #expect(chooser.takenOnce() == .numbers && chooser.takenOnce() == nil, "the first tap's, once")
        chooser.begin()
        chooser.stand()
        #expect(!chooser.standsInRow, "growing, its page is cut off as the start screen's")
        #expect(chooser.phase == .leaving, "and never open again")
    }

    @Test func theLinesInBothLanguages() {
        #expect(DashboardLayout.allCases.map { $0.line(.english) } == [
            "The month in three numbers, then the months", "Three numbers above one list", "The graph above your categories"])
        #expect(DashboardLayout.allCases.map { $0.line(.german) } == [
            "Der Monat in drei Zahlen, darunter die Monate", "Drei Zahlen über einer Liste",
            "Das Diagramm über deinen Kategorien"])
    }

    // MARK: what the cards show

    /// The layouts not in use show the month they would open on, not the one picked in the layout in use; what is then put in
    /// use is the same month.
    @Test func theOtherCardsShowTheMonthTheyOpenOn() async throws {
        let phone = try await PhoneTest.backend(chosen: ["groceries", "salary"])
        _ = try await phone.importFiles([PhoneTest.vrBank([("01.08.2026", "Fiktiv Werke GmbH", "Gehalt", 200_000),
                                                           ("05.09.2026", "REWE Markt GmbH", "REWE", -6_000),
                                                           ("05.10.2026", "REWE Markt GmbH", "REWE", -7_000)])])
        let store = DashboardStore(phone: phone)
        await store.reload()
        #expect(store.month(.opening)?.key == store.month(.current)?.key)
        store.showCurrent(month: "2026-08")
        #expect(store.month(.current)?.key == "2026-08" && store.month(.opening)?.key == "2026-10")
        #expect(store.result(.opening)?.value == -70 && store.result(.current)?.value == 2000)
        #expect(store.rows(side: .expenses, scope: .opening).map(\.id) == ["Groceries"])
        var place = DashboardPlace()
        place.showStart(in: store)
        #expect(store.month(.current)?.key == store.month(.opening)?.key)
        #expect(DashboardScope.opening.isCurrent && DashboardScope.opening.isMonth && !DashboardScope.overview.isCurrent)
    }

    /// A card's lists stand where the start screen's do, and only the start screen says where that is.
    @Test func onlyTheStartScreenKeepsItsPlace() {
        let scroll = StartScroll()
        StartRest.keeps(scroll).kept?[.income] = 140
        #expect(scroll[.income] == 140 && scroll[.expenses] == 0)
        let card = StartRest.picture(scroll, in: LayoutChooser(origin: .start, inUse: .graph))
        #expect(card.kept == nil && card.isPicture)
        #expect(StartRest.unkept.kept == nil && !StartRest.unkept.isPicture && !StartRest.keeps(scroll).isPicture)
        scroll.reset()
        #expect(scroll[.income] == 0)
    }

    // MARK: its window

    /// Above the app and below the app switcher's cover and the lock; VoiceOver reads it alone, or under the lock nothing of it.
    @Test func itsWindowLiesOverTheApp() throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let before = Set(scene.windows.map(ObjectIdentifier.init))
        let app = UIWindow(windowScene: scene)
        app.rootViewController = UIViewController()
        app.overrideUserInterfaceStyle = .dark
        app.isHidden = false
        defer { app.isHidden = true }
        let view = LayoutChooserWindowView()
        app.rootViewController?.view.addSubview(view)
        func others() -> [UIWindow] { scene.windows.filter { !before.contains(ObjectIdentifier($0)) && $0 !== app && !$0.isHidden } }

        view.show(nil, locked: false)
        #expect(others().isEmpty && !app.accessibilityElementsHidden)
        view.show(AnyView(Text(verbatim: "Cards")), locked: false)
        let window = try #require(others().first)
        #expect(window.windowLevel > app.windowLevel && window.windowLevel < .alert)
        #expect(window.overrideUserInterfaceStyle == .dark, "red mode's look too")
        #expect(app.accessibilityElementsHidden && !window.accessibilityElementsHidden)
        view.show(AnyView(Text(verbatim: "Cards")), locked: true)
        #expect(others() == [window] && window.accessibilityElementsHidden && app.accessibilityElementsHidden)
        view.show(AnyView(Text(verbatim: "Cards")), locked: false)
        view.show(nil, locked: false)
        #expect(others().isEmpty && !app.accessibilityElementsHidden)
    }
}
