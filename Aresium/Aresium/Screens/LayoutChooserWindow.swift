import SwiftUI
import UIKit

/// The chooser of the layouts in a window of its own, above the start screen and Settings and below the app switcher's cover
/// and the lock. It is there and gone within a frame, with nothing sliding; and Settings, when it was opened from there,
/// closes unseen under it (as a cover over Settings it would go first, and leave Settings standing there for two seconds).
/// `ContentView` keeps it in its background.
struct LayoutChooserWindow<Content: View>: UIViewRepresentable {
    /// nil: no chooser is open.
    let content: Content?
    /// The lock lies over it: VoiceOver reads only that.
    let locked: Bool

    func makeUIView(context: Context) -> LayoutChooserWindowView { LayoutChooserWindowView() }

    func updateUIView(_ view: LayoutChooserWindowView, context: Context) {
        view.show(content.map { AnyView($0.environment(\.locale, AppLanguage.current.locale)) }, locked: locked)
    }

    static func dismantleUIView(_ view: LayoutChooserWindowView, coordinator: ()) { view.show(nil, locked: false) }
}

final class LayoutChooserWindowView: UIView {
    private var chooserWindow: UIWindow?
    private weak var appWindow: UIWindow?

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
    }

    required init?(coder: NSCoder) { nil }

    func show(_ content: AnyView?, locked: Bool) {
        guard let content else { return close(locked: locked) }
        if let chooserWindow, let host = chooserWindow.rootViewController as? UIHostingController<AnyView> {
            chooserWindow.overrideUserInterfaceStyle = appWindow?.overrideUserInterfaceStyle ?? .unspecified
            host.rootView = content
        } else if let appWindow = window, let scene = appWindow.windowScene {
            let host = UIHostingController(rootView: content)
            host.view.backgroundColor = .clear
            host.view.accessibilityViewIsModal = true
            let chooserWindow = UIWindow(windowScene: scene)
            chooserWindow.windowLevel = .normal + 1
            chooserWindow.backgroundColor = .clear
            // The look the app shows now (its choice, or red mode's), before anything is drawn: a graph keeps its first one.
            chooserWindow.overrideUserInterfaceStyle = appWindow.overrideUserInterfaceStyle
            chooserWindow.rootViewController = host
            chooserWindow.isHidden = false
            self.chooserWindow = chooserWindow
            self.appWindow = appWindow
        }
        chooserWindow?.accessibilityElementsHidden = locked
        appWindow?.accessibilityElementsHidden = true
    }

    private func close(locked: Bool) {
        guard let chooserWindow else { return }
        chooserWindow.isHidden = true
        chooserWindow.rootViewController = nil
        self.chooserWindow = nil
        appWindow?.accessibilityElementsHidden = locked
        if !locked { UIAccessibility.post(notification: .screenChanged, argument: nil) }
    }
}
