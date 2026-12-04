import SwiftUI
import UIKit

// What UIKit tells `DashboardCover` about the windows over the dashboard.

extension EnvironmentValues {
    /// The person's dashboard's; nil in the tour.
    @Entry var dashboardCover: DashboardCover? = nil
}

extension View {
    /// On the app's screen: the cover sees whether a window of the app's is open over it, whichever that is.
    func readsWindows(for cover: DashboardCover) -> some View {
        background {
            WindowMark { view in
                cover.isCovered = { [weak view] in view?.window?.rootViewController?.presentedViewController != nil }
            }
        }
    }

    /// On the content of a payment's page: it closes for a link, a message or a shared file (`DashboardCover.makeWay`).
    func makesWay(for cover: DashboardCover?) -> some View {
        background { if let cover { MakesWay(cover: cover).accessibilityHidden(true) } }
    }
}

private struct WindowMark: UIViewRepresentable {
    let made: (UIView) -> Void

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        made(view)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {}
}

private struct MakesWay: UIViewRepresentable {
    let cover: DashboardCover

    func makeUIView(context: Context) -> MakesWayMark {
        let view = MakesWayMark()
        view.isUserInteractionEnabled = false
        cover.pages.add(view)
        return view
    }

    func updateUIView(_ view: MakesWayMark, context: Context) {}
}

final class MakesWayMark: UIView {
    /// Closes the sheet this is in. It stays while a swipe down wouldn't close it (its name is being changed) and while another
    /// window lies over it (the category's, a payback's, a question). One over a day's page goes with that.
    func makeWay() {
        guard let sheet, sheet.presentingViewController?.presentingViewController == nil,
              !sheet.isModalInPresentation, sheet.presentedViewController == nil else { return }
        sheet.dismiss(animated: true)
    }

    private var sheet: UIViewController? {
        guard window != nil, var found = sequence(first: self as UIResponder, next: \.next).lazy
            .compactMap({ $0 as? UIViewController }).first else { return nil }
        while let parent = found.parent { found = parent }
        return found
    }
}
