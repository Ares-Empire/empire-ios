import SwiftUI
import UIKit

/// The app's own windows over its screen, as UIKit and the pages that open them have them. Asked when it matters and never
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
    var areOpen: Bool { first != nil || askers.allObjects.contains { $0.window != nil && $0.isAsking() } }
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
                WindowMark { (mark: AskerMark) in
                    mark.isAsking = isAsking
                    cover.windows.askers.add(mark)
                }
            }
        }
    }
}

private final class AskerMark: UIView {
    var isAsking: () -> Bool = { false }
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

    func makeUIView(context: Context) -> Mark {
        let view = Mark()
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        made(view)
        return view
    }

    func updateUIView(_ view: Mark, context: Context) {}
}
