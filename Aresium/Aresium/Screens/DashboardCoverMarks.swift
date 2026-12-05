import SwiftUI
import UIKit

/// The app's own windows over its screen, as UIKit and the pages that open them have them. Asked when it matters, not
/// remembered: a sheet goes in many ways (with the list it came from, with the data, with a language switch), and one missed
/// would hold back all that waits.
@MainActor
final class AppWindows {
    fileprivate weak var screen: UIView?
    fileprivate let marks = NSHashTable<UIView>.weakObjects()
    fileprivate let askers = NSHashTable<AskerMark>.weakObjects()

    /// One is open, still closes, or was asked for and isn't there yet (`asksForWindow`). iOS opens no other then: asked for, it
    /// may never come, and stays asked for. SwiftUI has run a window's `onDismiss` by the time UIKit lets go of it (measured: a
    /// button, a swipe down, UIKit's own), so what that opens is there before this is false.
    var areOpen: Bool {
        let isThere = first != nil
        return askers.allObjects.contains { $0.expectsWindow(isThere: isThere) } || isThere
    }
    private var first: UIViewController? { screen?.window?.rootViewController?.presentedViewController }

    /// Once none is open: asks again for what never came because another window did (`asksForWindow`). False if there is nothing.
    func askAgain() -> Bool { askers.allObjects.contains { $0.asksAgain() } }

    /// Closes the window that is open if it is the only one and says that it holds nothing (`makesWay`); `done` once it has
    /// gone, or at once when there is none or it stays.
    func makeWay(animated: Bool, done: @escaping () -> Void) {
        guard let first, first.presentedViewController == nil, !first.isBeingDismissed,
              marks.allObjects.contains(where: { $0.isDescendant(of: first.view) }) else { return done() }
        first.dismiss(animated: animated, completion: done)
    }
}

extension EnvironmentValues {
    @Entry var dashboardCover: DashboardCover? = nil
}

extension View {
    /// On the app's screen, which the windows lie over.
    func readsWindows(_ windows: AppWindows) -> some View {
        background { WindowMark { windows.screen = $0 } }
    }

    /// On what a window shows first, while nothing in it is typed, picked or being saved: the window then closes by itself for
    /// something from outside (`DashboardCover`). On a page that can be pushed away, not around its stack: what is pushed may
    /// hold something.
    func makesWay(_ holdsNothing: Bool = true) -> some View { modifier(MakesWay(holdsNothing: holdsNothing)) }

    /// On a page that opens windows, with the ids of what its values show (nil for none): from the tap to the window in UIKit a
    /// tenth of a second goes by, in which nothing else may ask for the screen. A page that is gone asks for nothing, whatever its
    /// values still say. `again` is for what must not be lost (`AppWindows.askAgain`): it makes a new request of the same.
    func asksForWindow(_ asked: @escaping () -> [AnyHashable?], again: (() -> Void)? = nil) -> some View {
        modifier(AsksForWindow(asked: asked, again: again))
    }
}

private struct AsksForWindow: ViewModifier {
    let asked: () -> [AnyHashable?]
    let again: (() -> Void)?
    @Environment(\.dashboardCover) private var cover

    func body(content: Content) -> some View {
        content.background {
            if let cover {
                WindowMark<AskerMark>(made: { cover.windows.askers.add($0) }, updated: { $0.update(asked, again) })
            }
        }
    }
}

private final class AskerMark: UIView {
    private var asked: () -> [AnyHashable?] = { [] }
    private var again: (() -> Void)?
    /// What it asked for when last looked at, and when that was first seen without a window.
    private var last: [AnyHashable?] = []
    private var since: ContinuousClock.Instant?
    /// A window was there, and something is still asked for: that one was another's, as a window takes its own value with it.
    private var sawAnother = false

    /// Whenever the page changes.
    func update(_ asked: @escaping () -> [AnyHashable?], _ again: (() -> Void)?) {
        (self.asked, self.again) = (asked, again)
        _ = isAsking()
    }

    private func isAsking() -> Bool {
        let now = window == nil ? [] : asked()
        if now != last { (last, since) = (now, nil) }
        let isAsking = now.contains { $0 != nil }
        if !isAsking { sawAnother = false }
        return isAsking
    }

    /// Only for a second: what UIKit refused isn't coming, though SwiftUI leaves its value set, and holds nothing back.
    func expectsWindow(isThere: Bool) -> Bool {
        guard isAsking() else { return false }
        if isThere {
            (since, sawAnother) = (nil, true)
            return false
        }
        let now = ContinuousClock.now, start = since ?? now
        since = start
        return now - start < .seconds(1)
    }

    /// Not without another window in between: then it is only slow (the file picker takes seconds at times).
    func asksAgain() -> Bool {
        guard let again, isAsking(), sawAnother else { return false }
        sawAnother = false
        again()
        return true
    }
}

private struct MakesWay: ViewModifier {
    let holdsNothing: Bool
    @Environment(\.dashboardCover) private var cover

    func body(content: Content) -> some View {
        content.background {
            if holdsNothing, let cover { WindowMark { cover.windows.marks.add($0) } }
        }
    }
}

private struct WindowMark<Mark: UIView>: UIViewRepresentable {
    let made: (Mark) -> Void
    var updated: (Mark) -> Void = { _ in }

    func makeUIView(context: Context) -> Mark {
        let view = Mark()
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        made(view)
        return view
    }

    func updateUIView(_ view: Mark, context: Context) { updated(view) }
}
