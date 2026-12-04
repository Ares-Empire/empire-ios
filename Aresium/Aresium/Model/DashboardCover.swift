import Observation
import SwiftUI

// What lies over the dashboard and makes way for something from outside: a widget's link, the tap on a message, a shared file.
// What that leads to would open under Settings or the quick sort, where nobody sees it. Settings and the chooser of the layouts
// are kept here, a day's page and the quick sort in `DashboardPlace`; a payment's page, which any list can have opened, says
// by itself that it makes way (`makesWay`). Every other window (the guide, the categories' list, an import's or a receipt's,
// Add cash) can hold something typed or not answered yet, so it stays, over what was led to.

@MainActor @Observable
final class DashboardCover {
    /// The layout in use (Settings → Dashboard → Layout, brief 390), which the chooser changes.
    let layout: LayoutChoice
    /// Where the start screen's lists rest, for the chooser's card of the layout in use.
    let startScroll = StartScroll()
    var showsSettings = false
    /// The chooser of the layouts while it is open, over the start screen or over Settings.
    private(set) var chooser: LayoutChooser?
    /// Contact & support in Settings holds a message not sent yet: Settings then stays too.
    @ObservationIgnored var holdsMessage = false
    /// Settings are on the screen: after they were closed until they have slid away.
    @ObservationIgnored private var settingsStand = false
    /// They close under the chooser, in the next update.
    @ObservationIgnored private var settingsClosing = false
    /// Whether any window of the app's is open over its screen or still closes (`readsWindows`). Asked when it matters and never
    /// remembered: a sheet goes in many ways (with the list it came from, with the data, with a language switch), and one missed
    /// would hold back every window after it.
    @ObservationIgnored var isCovered: () -> Bool = { false }
    /// Each closes a payment's page, unless something typed or another window holds it.
    @ObservationIgnored let pages = NSHashTable<MakesWayMark>.weakObjects()
    @ObservationIgnored private var waiting: [() -> Void] = []
    @ObservationIgnored private var watch: Task<Void, Never>?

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
        pages.allObjects.forEach { $0.makeWay() }
    }

    /// Opens a window of the app's: at once, or when no other is left. iOS opens none while another is open or still closes: asked
    /// for then, it never comes, and stays asked for, so that asking again does nothing either.
    func whenClear(_ open: @escaping () -> Void) {
        waiting.append(open)
        openWaiting()
        guard !waiting.isEmpty, watch == nil else { return }
        watch = Task {
            while !waiting.isEmpty {
                try? await Task.sleep(for: .milliseconds(50))
                openWaiting()
            }
            watch = nil
        }
    }

    private func openWaiting() {
        guard !isCovered() else { return }
        let ready = waiting
        waiting = []
        ready.forEach { $0() }
    }

    // MARK: Settings

    func settingsAppeared() { settingsStand = true }

    /// They have slid away.
    func settingsGone() {
        settingsStand = false
        if chooser?.origin == .settings { chooser = nil }                              // it covered them as they closed
    }

    private func closeSettings() {
        guard showsSettings, !holdsMessage else { return }
        guard chooser != nil else { return showsSettings = false }
        // Under the chooser, where it isn't seen, and in an update of its own: in one with what a link changes, the start
        // screen kept the old month's name over the new month's sums (a `ViewThatFits` under a sheet that goes at once).
        settingsClosing = true
        Task {
            settingsClosing = false
            var quiet = SwiftUI.Transaction()
            quiet.disablesAnimations = true
            withTransaction(quiet) { showsSettings = false }
        }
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
        if settingsStand, settingsClosing || !showsSettings { return }
        chooser = nil
    }
}
