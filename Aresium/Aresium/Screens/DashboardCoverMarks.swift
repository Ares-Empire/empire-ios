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
    /// never comes, and stays asked for. SwiftUI has run a window's `onDismiss` by the time UIKit lets go of it (measured: a
    /// button, a swipe down, UIKit's own), so what that opens is there before this is false.
    var areOpen: Bool {
        let isThere = first != nil
        return askers.allObjects.contains { $0.expectsWindow(isThere: isThere) } || isThere
    }
    private var first: UIViewController? { screen?.window?.rootViewController?.presentedViewController }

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

    /// On a page that opens windows, with the values that show them: from the tap to the window in UIKit a tenth of a second goes
    /// by, in which nothing else may ask for the screen. A page that is gone asks for nothing, whatever its values still say.
    func asksForWindow(_ isAsking: @escaping () -> Bool) -> some View { modifier(AsksForWindow(isAsking: isAsking)) }
}

private struct AsksForWindow: ViewModifier {
    let isAsking: () -> Bool
    @Environment(\.dashboardCover) private var cover

    func body(content: Content) -> some View {
        content.background {
            if let cover {
                WindowMark<AskerMark>(made: { cover.windows.askers.add($0) }, updated: { $0.isAsking = isAsking })
            }
        }
    }
}

private final class AskerMark: UIView {
    /// Set anew whenever the page changes.
    var isAsking: () -> Bool = { false } { didSet { if !isAsking() { since = nil } } }
    /// When it was first seen asking without a window.
    private var since: ContinuousClock.Instant?

    /// Only for a second: a sheet asked for while the file picker is on its way is refused by UIKit, and SwiftUI leaves its value
    /// set. It isn't coming then, and holds nothing back.
    func expectsWindow(isThere: Bool) -> Bool {
        guard window != nil, isAsking(), !isThere else { since = nil; return false }
        let now = ContinuousClock.now, start = since ?? now
        since = start
        return now - start < .seconds(1)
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
