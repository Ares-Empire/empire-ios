import SwiftUI
import Testing
import UIKit
@testable import Aresium

/// Brief 390, the chooser: where its cards stand, what a finger does to the row, what is put in use, and what its cards show.
/// Made-up payments.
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

    // MARK: the finger

    @Test func theRowFollowsTheFingerAndResistsPastItsEnds() {
        #expect(abs(row.position(from: 0, draggedBy: -row.pitch) - 1) < 0.001, "a card's width is a card")
        #expect(abs(row.position(from: 2, draggedBy: row.pitch / 2) - 1.5) < 0.001)
        let first = row.position(from: 0, draggedBy: 100), second = row.position(from: 0, draggedBy: 200)
        #expect(first < 0 && first > -100 / row.pitch && second < first && second > 2 * first, "ever less")
        #expect(row.position(from: 0, draggedBy: 10_000) > -1 && row.position(from: 2, draggedBy: -10_000) < 3)
    }

    @Test func liftedItGoesOnAfterAQuarterOfTheWayOrALightFlick() {
        func rest(_ position: CGFloat, _ speed: CGFloat, from start: CGFloat, goal: CGFloat? = nil) -> Int {
            row.rest(at: position, velocity: -speed * row.pitch, start: start, goal: goal ?? start)
        }
        #expect(rest(0.2, 0, from: 0) == 0 && rest(0.3, 0, from: 0) == 1 && rest(1.3, 0.2, from: 1) == 2)
        #expect(rest(1.8, 0, from: 2) == 2 && rest(1.7, 0, from: 2) == 1 && rest(0.7, 0, from: 2) == 0, "the same way back")
        #expect(rest(0.4, 0, from: 0.4, goal: 1) == 0 && rest(0.6, 0, from: 0.6, goal: 1) == 1, "only held: the nearest")
        #expect(rest(0.1, 0.5, from: 0) == 1 && rest(1.9, -0.5, from: 2) == 1, "a light flick goes on")
        #expect(rest(0.02, 3, from: 0) == 0 && rest(1.98, -3, from: 2) == 2, "a tap that trembles doesn't")
        #expect(rest(0.1, 3, from: 0) == 1 && rest(1.9, -3, from: 2) == 1, "a short flick goes on")
        #expect(rest(0.1, 30, from: 0) == 1, "however fast, by one")
        #expect(rest(0.4, 3, from: 0.3, goal: 1) == 2, "a second flick while the row still moves is a second card")
        #expect(rest(0.6, -3, from: 0) == 0, "flicked back: not on to the next")
        #expect(rest(-0.1, -3, from: 0) == 0 && rest(2.1, 3, from: 2) == 2, "the ends are the ends")
    }

    @Test func aTapFindsItsCard() {
        #expect(row.card(at: CGPoint(x: 201, y: 400), position: 1) == 1)
        #expect(row.card(at: CGPoint(x: 395, y: 400), position: 1) == 2 && row.card(at: CGPoint(x: 5, y: 400), position: 1) == 0)
        #expect(row.card(at: CGPoint(x: 5, y: 400), position: 0) == nil, "nothing before the first")
        #expect(row.card(at: CGPoint(x: 201, y: 700), position: 1) == nil && row.card(at: CGPoint(x: 201, y: 90), position: 1) == nil)
    }

    /// A tap counts only while the cards rest: the card at the side is no longer there, or not yet, in a motion.
    @Test func aTapCountsOnlyWhileTheCardsRest() {
        let chooser = LayoutChooser(origin: .start, inUse: .numbers)
        let middle = CGPoint(x: 201, y: 400), side = CGPoint(x: 395, y: 400)
        chooser.begin()
        #expect(chooser.card(at: middle, in: row) == nil && chooser.card(at: side, in: row) == nil, "still opening")
        chooser.stand()
        #expect(chooser.card(at: middle, in: row) == .numbers && chooser.card(at: side, in: row) == .categories)
        chooser.move(to: 1)                                     // the tap on the one at the side, and at once another
        for shown in [0, 0.1, 0.5, 0.95] {
            chooser.shown = shown
            #expect(chooser.card(at: middle, in: row) == nil && chooser.card(at: side, in: row) == nil)
        }
        chooser.shown = 1
        #expect(chooser.card(at: middle, in: row) == .categories && chooser.card(at: side, in: row) == .graph)
        #expect(chooser.leave(with: .categories) && chooser.card(at: middle, in: row) == nil, "on its way out")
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
