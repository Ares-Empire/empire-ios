import Observation
import SwiftUI

// What lies over the dashboard, and how something from outside gets to it: a widget's link, the tap on a message, an import
// link, a shared file (brief 390).
//
// A link waits in one slot, where a newer one takes its place, and until it is followed nothing on the dashboard changes. The
// chooser of the layouts goes for it, and so does a window that says it holds nothing (`makesWay`), if it is the only one:
// Settings on their first page, a day's page, a payment's page that isn't being changed, the quick sort while no name waits and
// nothing is saved. Every other one stays until the person closes it. `ContentView.takeTurn` follows the link once no window is
// left.

@MainActor @Observable
final class DashboardCover {
    /// The layout in use (Settings → Dashboard → Layout, brief 390), which the chooser changes.
    let layout: LayoutChoice
    /// Where the start screen's lists rest, for the chooser's card of the layout in use.
    let startScroll = StartScroll()
    /// Where the person's dashboard is (pushed screens, Current/Overview, the page, the open payment).
    var place = DashboardPlace()
    var showsSettings = false
    /// The chooser of the layouts while it is open, over the start screen or over Settings.
    private(set) var chooser: LayoutChooser?
    /// The slot: where something from outside leads, not followed yet.
    private(set) var link: AresiumURL?
    @ObservationIgnored let windows = AppWindows()

    init(layout: LayoutChoice) { self.layout = layout }

    // MARK: something from outside

    func receive(_ link: AresiumURL, in store: DashboardStore) {
        self.link = link
        makeWay(in: store)
    }

    /// Once: the link leaves the slot, and the dashboard shows where it leads. The import's file picker is the owner's.
    func follow(in store: DashboardStore) -> AresiumURL? {
        guard let link else { return nil }
        self.link = nil
        place.follow(link, in: store)
        return link
    }

    func forgetLink() { link = nil }

    /// A layout just taken in the chooser is in use first, so its start screen doesn't come after what was led to.
    func makeWay(in store: DashboardStore) {
        let chooser = chooser
        if let chooser {
            putInUse(from: chooser, in: store)
            chooser.giveWay()
        }
        // In an update of its own: in one with the new layout, the start screen kept the old month's name over the new month's
        // sums (a `ViewThatFits` under a sheet that goes at once).
        Task { closeWindow(under: chooser) }
    }

    /// The data is gone or opens anew: nothing stays, and nothing waits.
    func closeAll() {
        place = DashboardPlace()
        showsSettings = false
        chooser = nil
        link = nil
    }

    // MARK: the chooser

    func openChooser(from origin: LayoutChooser.Origin, hasStart: Bool) {
        guard chooser == nil else { return }
        chooser = LayoutChooser(origin: origin, inUse: layout.layout, hasStart: hasStart)
    }

    /// The layout taken in a chooser is put in use and the start screen shows as it opens in it: once, when its card fills the
    /// screen, or before that when something from outside comes. An old chooser's end changes nothing.
    func putInUse(from chooser: LayoutChooser, in store: DashboardStore) {
        guard chooser === self.chooser, let taken = chooser.takenOnce() else { return }
        layout.use(taken)
        place.showStart(in: store)
        startScroll.reset()
    }

    /// A chooser's own way out is over: what is under it looks as its last card does. After a layout was put in use Settings,
    /// which it was opened from, go with it.
    func ended(_ chooser: LayoutChooser) {
        guard chooser === self.chooser else { return }
        if chooser.hasStart, layout.layout != chooser.inUse { closeWindow(under: chooser) } else { self.chooser = nil }
    }

    /// The window that holds nothing closes; under the chooser at once and unseen, and the chooser goes after it.
    private func closeWindow(under chooser: LayoutChooser?) {
        windows.makeWay(animated: chooser == nil) { [self] in
            if let chooser, chooser === self.chooser { self.chooser = nil }
        }
    }
}
