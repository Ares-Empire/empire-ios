import Observation
import SwiftUI

// What lies over the dashboard and makes way for something from outside: a widget's link, the tap on a message, a shared file.
// What that leads to would open under Settings or the quick sort, where nobody sees it. Settings and the chooser of the layouts
// are kept here, a day's page and the quick sort in `DashboardPlace`. Every other window (the guide, the categories' list, an
// import's or a receipt's, Add cash) can hold something typed or not answered yet, so it stays, over what was led to.

@MainActor @Observable
final class DashboardCover {
    /// The sheets that make way.
    enum Sheet { case settings, day, quickSort }

    /// The layout in use (Settings → Dashboard → Layout, brief 390), which the chooser changes.
    let layout: LayoutChoice
    /// Where the start screen's lists rest, for the chooser's card of the layout in use.
    let startScroll = StartScroll()
    var showsSettings = false
    /// The chooser of the layouts while it is open, over the start screen or over Settings.
    private(set) var chooser: LayoutChooser?
    /// Contact & support in Settings holds a message not sent yet: Settings then stays too.
    @ObservationIgnored var holdsMessage = false
    /// The sheets on the screen. One that was closed is there until it has slid away, and no other window opens meanwhile.
    @ObservationIgnored private var onScreen: Set<Sheet> = []
    @ObservationIgnored private var waiting: [() -> Void] = []

    init(layout: LayoutChoice) { self.layout = layout }

    // MARK: something from outside

    /// Where a widget's link or a message's tap leads, with what lay over it gone.
    func follow(_ link: AresiumURL, place: inout DashboardPlace, in store: DashboardStore) {
        makeWay(place: &place, in: store)
        place.follow(link, in: store)
    }

    /// A layout just taken in the chooser is in use first, so its start screen doesn't come after what was led to.
    func makeWay(place: inout DashboardPlace, in store: DashboardStore) {
        if let chooser {
            putInUse(from: chooser, place: &place, in: store)
            chooser.giveWay()
        }
        closeSettings()
        removeChooser()
        place.closeSheets()
    }

    /// Opens a window of the app's: at once, or when the last of the sheets is gone.
    func whenClear(_ open: @escaping () -> Void) {
        waiting.append(open)
        openWaiting()
    }

    private func openWaiting() {
        guard onScreen.isEmpty else { return }
        let ready = waiting
        waiting = []
        ready.forEach { $0() }
    }

    // MARK: the sheets

    func appeared(_ sheet: Sheet) { onScreen.insert(sheet) }

    /// It has slid away.
    func gone(_ sheet: Sheet) {
        onScreen.remove(sheet)
        if sheet == .settings, chooser?.origin == .settings { chooser = nil }          // it covered Settings as that closed
        openWaiting()
    }

    private func closeSettings() {
        guard showsSettings, !holdsMessage else { return }
        guard chooser != nil else { return showsSettings = false }
        // Under the chooser, where it isn't seen.
        var quiet = SwiftUI.Transaction()
        quiet.disablesAnimations = true
        withTransaction(quiet) { showsSettings = false }
    }

    /// The data is gone or opens anew: nothing stays, and nothing waits.
    func closeAll() {
        waiting = []
        showsSettings = false
        chooser = nil
    }

    // MARK: the chooser

    func openChooser(from origin: LayoutChooser.Origin, hasStart: Bool) {
        guard chooser == nil else { return }
        chooser = LayoutChooser(origin: origin, inUse: layout.layout, hasStart: hasStart)
    }

    /// The layout taken in a chooser is put in use and the start screen shows as it opens in it: once, when its card fills the
    /// screen, or before that when something from outside comes. An old chooser's end changes nothing.
    func putInUse(from chooser: LayoutChooser, place: inout DashboardPlace, in store: DashboardStore) {
        guard chooser === self.chooser, let taken = chooser.takenOnce() else { return }
        layout.use(taken)
        place.showStart(in: store)
        startScroll.reset()
    }

    /// A chooser's own way out is over: what is under it looks as its last card does. After a layout was put in use Settings,
    /// which it was opened from, goes with it.
    func ended(_ chooser: LayoutChooser) {
        guard chooser === self.chooser else { return }
        if chooser.hasStart, layout.layout != chooser.inUse { closeSettings() }
        removeChooser()
    }

    /// At once, but after Settings while that closes: without the chooser over it, it would stand there for two seconds.
    private func removeChooser() {
        if onScreen.contains(.settings), !showsSettings { return }
        chooser = nil
    }
}
