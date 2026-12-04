import SwiftUI
import Testing
import UIKit
@testable import Aresium

/// The windows over the dashboard in a real window, with the real `DashboardStack`: however one goes, what waits for it opens, and
/// not while it still slides away (brief 390). Without that an import link never opens the file picker again until the app starts
/// anew. Made-up payments.
@MainActor
struct CoverSheetTests {
    enum Window: CaseIterable { case day, quickSort, payment, settings, guide }

    enum Way: CaseIterable {
        /// A link, the window's own button, a swipe down.
        case closed
        case closedWhileItOpens
        /// The tour or the first screen in the dashboard's place (the data deleted, an export restored, the tour started); the day,
        /// the quick sort or the payment may stay chosen.
        case stackTakenAway
        /// The store gone or opened anew: everything closed and the stack taken away in one go (`closeStoreScreens`).
        case storeGone
        case stackBackAtOnce
        /// iOS itself or a language switch, which closes every window.
        case dismissedByUIKit
    }

    @Test(arguments: Window.allCases, Way.allCases)
    func whatWaitsOpensOnceTheWindowIsGone(window: Window, way: Way) async throws {
        let app = try await CoverProbe.shown()
        defer { app.close() }
        app.open(window)
        if way == .closedWhileItOpens { try await app.wait { app.sheetIsUp } } else { try await app.wait { app.sheetStands } }

        switch way {
        case .closed, .closedWhileItOpens: app.closeAll()
        case .stackTakenAway:
            app.probe.stands = false
            if window == .settings || window == .guide { app.closeAll() }           // they lie over whatever stands there
        case .storeGone:
            app.closeAll()
            app.probe.cover.closeAll()
            app.probe.stands = false
        case .stackBackAtOnce:
            app.probe.stands = false
            app.closeAll()
            try await Task.sleep(for: .milliseconds(5))
            app.probe.stands = true
        case .dismissedByUIKit: app.window.rootViewController?.dismiss(animated: true)
        }
        try await app.expectNextOpens()
    }

    /// A payment's page makes way in any list; the quick sort, a day's page and Settings by the state that shows them
    /// (`DashboardCoverTests`); the guide stays, and what was asked for comes after it.
    @Test(arguments: [Window.day, .quickSort, .payment, .settings, .guide])
    func aLinkClosesTheWindowsThatMakeWay(window: Window) async throws {
        let app = try await CoverProbe.shown()
        defer { app.close() }
        app.open(window)
        try await app.wait { app.sheetStands }
        app.probe.cover.follow(.importData, place: &app.probe.place, in: app.probe.store)
        if window == .guide {
            app.askForNext()
            try await Task.sleep(for: .milliseconds(400))
            #expect(app.sheetStands && !app.probe.showsNext)
            app.closeAll()
            try await app.wait { app.probe.nextAppeared }
        } else {
            try await app.expectNextOpens()
            #expect(app.probe.place.payment == nil && !app.probe.cover.showsSettings)
        }
    }

    /// What has another window over it stays for a link, and so does what a swipe down wouldn't close (a name being changed, as
    /// the payment's page says it).
    @Test(arguments: [true, false])
    func aPaymentsPageThatHoldsSomethingStays(typed: Bool) async throws {
        let app = try await CoverProbe.shown()
        defer { app.close() }
        if typed { app.probe.showsTypedPage = true } else { app.open(.payment) }
        try await app.wait { app.sheetStands }
        let page = try #require(app.window.rootViewController?.presentedViewController)
        if !typed { page.present(UIAlertController(title: "Question", message: nil, preferredStyle: .alert), animated: false) }
        app.probe.cover.follow(.importData, place: &app.probe.place, in: app.probe.store)
        app.askForNext()
        try await Task.sleep(for: .milliseconds(400))
        #expect(app.window.rootViewController?.presentedViewController === page && app.sheetStands && !app.probe.showsNext)
        app.window.rootViewController?.dismiss(animated: false)
        try await app.wait { app.probe.nextAppeared }
    }
}

@MainActor @Observable
private final class Probe {
    var place = DashboardPlace()
    var stands = true
    var showsGuide = false
    /// Stands in for a payment's page whose name is being changed.
    var showsTypedPage = false
    /// The window that waited.
    var showsNext = false
    @ObservationIgnored var nextAppeared = false
    @ObservationIgnored let cover = DashboardCover(layout: LayoutChoice(.graph))
    @ObservationIgnored let store: DashboardStore

    init(store: DashboardStore) { self.store = store }
}

/// Settings over the dashboard's stack or what stands in its place, and a window on a view of its own, as in `ContentView`.
private struct ProbeScreen: View {
    @Bindable var probe: Probe

    var body: some View {
        @Bindable var cover = probe.cover
        let palette = Palette(theme: .light)
        Group {
            if probe.stands {
                DashboardStack(store: probe.store, palette: palette, place: $probe.place, layout: .graph, graphMoves: false,
                               band: AresiumBand(palette: palette, width: 402, hidden: false) { _ in }, cover: probe.cover) { _ in
                    Text(verbatim: "Header")
                } root: {
                    Text(verbatim: "Start")
                }
            } else {
                Text(verbatim: "Tour")
            }
        }
        .sheet(isPresented: $cover.showsSettings) {
            Text(verbatim: "Settings")
        }
        .sheet(isPresented: $probe.showsGuide) { Text(verbatim: "Guide") }
        .sheet(isPresented: $probe.showsTypedPage) {
            Text(verbatim: "Page").interactiveDismissDisabled().makesWay(for: probe.cover)
        }
        .background {
            Color.clear.sheet(isPresented: $probe.showsNext) {
                Text(verbatim: "Next").onAppear { probe.nextAppeared = true }
            }
        }
        .readsWindows(for: probe.cover)
    }
}

@MainActor
private final class CoverProbe {
    let probe: Probe
    let window: UIWindow

    static func shown() async throws -> CoverProbe {
        let phone = try await PhoneTest.backend(chosen: ["groceries"])
        _ = try await phone.importFiles([PhoneTest.vrBank([("05.10.2026", "REWE Markt GmbH", "REWE", -7_000),
                                                           ("06.10.2026", "Fiktiver Verein", "Beitrag", -1_000)])])
        let store = DashboardStore(phone: phone)
        await store.reload()
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        return CoverProbe(Probe(store: store), scene: scene)
    }

    private init(_ probe: Probe, scene: UIWindowScene) {
        self.probe = probe
        window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: ProbeScreen(probe: probe))
        window.layer.speed = 4                                                          // the sheets' motions, for a quick test
        window.isHidden = false
    }

    func close() {
        window.rootViewController?.dismiss(animated: false)
        window.isHidden = true
        window.rootViewController = nil
    }

    func open(_ window: CoverSheetTests.Window) {
        switch window {
        case .day: probe.place.day = DayRoute(date: "2026-10-05", side: .expenses)
        case .quickSort: probe.place.quickSort = QuickSortFlow(store: probe.store)
        case .payment:
            probe.place.path = [DashboardRoute(category: "Groceries", side: .expenses, month: "2026-10")]
            probe.place.payment = probe.store.transactions(category: "Groceries", month: "2026-10", side: .expenses).first?.transaction
        case .settings: probe.cover.showsSettings = true
        case .guide: probe.showsGuide = true
        }
    }

    func closeAll() {
        probe.place.closeSheets()
        probe.place.payment = nil
        probe.cover.showsSettings = false
        probe.showsGuide = false
    }

    private(set) var askedTooEarly = false

    func askForNext() {
        probe.cover.whenClear { [self] in
            askedTooEarly = sheetIsUp
            probe.showsNext = true
        }
    }

    /// The window that waits comes up, over nothing else, and was not asked for while another was still there.
    func expectNextOpens() async throws {
        askForNext()
        try await wait { probe.nextAppeared && sheetStands }
        #expect(!askedTooEarly, "asked for while another window was still on the screen")
        #expect(presented?.presentedViewController == nil)
    }

    private var presented: UIViewController? { window.rootViewController?.presentedViewController }
    var sheetIsUp: Bool { presented?.viewIfLoaded?.window != nil }
    /// On the screen, with its motion over.
    var sheetStands: Bool { sheetIsUp && presented?.transitionCoordinator == nil && presented?.isBeingDismissed == false }

    struct TookTooLong: Error {}

    func wait(_ condition: () -> Bool) async throws {
        let start = ContinuousClock.now
        while !condition() {
            guard ContinuousClock.now - start < .seconds(10) else { throw TookTooLong() }
            try await Task.sleep(for: .milliseconds(4))
        }
    }
}
