import SwiftUI
import Testing
import UIKit
@testable import Aresium

/// The app's whole screen (`ContentView`) in a window of its own, on a store with made-up payments. It is used as with
/// VoiceOver: a control is found by what it is called, in the window on top, and activated.
@MainActor
final class ShownApp {
    let phone: PhoneBackend
    let models: ContentView.StoreModels
    let cover: DashboardCover
    let lock: AppLock
    let window: UIWindow
    private let storage = PhoneTest.storage()
    var store: DashboardStore { models.holder.dashboard }

    static let payments = [("01.08.2026", "Fiktiv Werke GmbH", "Gehalt", 200_000),
                           ("05.09.2026", "REWE Markt GmbH", "REWE", -6_000),
                           ("05.10.2026", "REWE Markt GmbH", "REWE", -7_000),
                           ("06.10.2026", "Fiktiver Verein", "Beitrag", -1_000)]

    /// - Parameter opened: else the store opens with `open()`, as after a cold start.
    init(_ layout: DashboardLayout = .numbers, chosen: [String] = ["groceries", "salary"], opened: Bool = true,
         code: String? = nil) async throws {
        phone = try await PhoneTest.backend(storage: storage, chosen: chosen)
        _ = try await phone.importFiles([PhoneTest.vrBank(Self.payments)])
        models = ContentView.StoreModels(dashboard: DashboardStore(widgetPublisher: .temporary(), clock: { ReceiptDay.date("2026-10-27") ?? .now }),
                                         outbox: .sample())
        cover = DashboardCover(layout: LayoutChoice(layout))
        lock = AppLock(storage: MemoryLockStorage(code.map { LockState(faceID: false, code: LockCodeHash.make($0, rounds: 1_000)) }),
                       marker: nil, authenticator: SampleAuthenticator(available: false, answer: .success), widget: nil,
                       rounds: 1_000, now: { .now })
        Accessibility.turnOn
        window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        window.rootViewController = UIHostingController(rootView: ContentView(lockWindow: LockWindow(lock: lock), arguments: [],
                                                                              testing: (models, cover)))
        window.layer.speed = 4                                                          // the motions, for a quick test
        window.makeKeyAndVisible()
        if opened { try await open() }
    }

    func open() async throws {
        await models.holder.showFixed(phone, storage: storage)
        try await wait("the dashboard") { self.store.dashboard != nil }
    }

    func close() {
        window.rootViewController?.dismiss(animated: false)
        window.isHidden = true
        window.rootViewController = nil
    }

    // MARK: what is on the screen

    /// The app's own windows over its screen, the lowest first.
    var windows: [UIViewController] {
        Array(sequence(first: window.rootViewController, next: { $0?.presentedViewController }).compactMap(\.self).dropFirst())
    }

    /// No motion is under way.
    var rests: Bool {
        func rests(_ controller: UIViewController) -> Bool {
            !controller.isBeingPresented && !controller.isBeingDismissed && controller.transitionCoordinator == nil
                && controller.children.allSatisfy(rests)
        }
        return ([window.rootViewController].compactMap(\.self) + windows).allSatisfy(rests)
    }

    private var topView: UIView? { (windows.last ?? window.rootViewController)?.view }

    /// The control called that, or with that in its name.
    func control(_ name: String) -> NSObject? {
        var parts: [NSObject] = []
        func collect(_ node: NSObject) {
            if node.isAccessibilityElement { parts.append(node) }
            ((node.accessibilityElements as? [NSObject]) ?? (node as? UIView)?.subviews ?? []).forEach(collect)
        }
        if let topView { collect(topView) }
        return parts.first { $0.accessibilityLabel == name } ?? parts.first { $0.accessibilityLabel?.contains(name) == true }
    }

    /// The field on top.
    var field: UITextField? {
        func find(_ view: UIView) -> UITextField? { view as? UITextField ?? view.subviews.lazy.compactMap(find).first }
        return topView.flatMap(find)
    }

    // MARK: using it

    func tap(_ name: String, line: Int = #line) async throws {
        try await wait("\(name), line \(line)") { self.rests && self.control(name) != nil }
        // An alert's buttons don't take it.
        if let alert = windows.last as? UIAlertController, let action = alert.actions.first(where: { $0.title == name }) {
            alert.perform(NSSelectorFromString("_dismissWithAction:"), with: action)
        } else {
            _ = control(name)?.accessibilityActivate()
        }
    }

    /// The arrow back of the window on top, which doesn't take it either.
    func goBack() async throws {
        func stack(_ controller: UIViewController) -> UINavigationController? {
            controller as? UINavigationController ?? controller.children.lazy.compactMap(stack).first
        }
        try await wait("the arrow back") { self.rests }
        _ = windows.last.flatMap(stack)?.popViewController(animated: true)
    }

    /// A long press on a row, then this in its menu.
    func hold(_ name: String, then item: String) async throws {
        try await wait("holding \(name)") { self.rests && self.control(name) != nil }
        let frame = window.convert(control(name)?.accessibilityFrame ?? .zero, from: nil)
        func menus(_ view: UIView) -> [UIContextMenuInteraction] {
            view.interactions.compactMap { $0 as? UIContextMenuInteraction } + view.subviews.flatMap(menus)
        }
        let show = NSSelectorFromString("_presentMenuAtLocation:")
        let menu = try #require(topView.map(menus)?.first { $0.responds(to: show) })
        typealias Show = @convention(c) (AnyObject, Selector, CGPoint) -> Void
        unsafeBitCast(menu.method(for: show), to: Show.self)(menu, show, CGPoint(x: frame.midX, y: frame.midY))
        func shown(_ view: UIView) -> [UIMenu] {
            (view.responds(to: NSSelectorFromString("displayedMenu")) ? [view.value(forKey: "displayedMenu") as? UIMenu].compactMap(\.self) : [])
                + view.subviews.flatMap(shown)
        }
        func action(_ menu: UIMenu) -> UIAction? {
            menu.children.lazy.compactMap { ($0 as? UIMenu).flatMap(action) ?? $0 as? UIAction }.first { $0.title == item }
        }
        var found: UIAction?
        try await wait("the menu's \(item)") {
            found = self.rests ? shown(self.window).lazy.compactMap(action).first : nil
            return found != nil
        }
        found?.performWithSender(nil, target: nil)
        menu.dismissMenu()
    }

    func type(_ text: String) async throws {
        try await wait("a field for \(text)") { self.rests && self.field != nil }
        field?.becomeFirstResponder()
        field?.selectAll(nil)
        field?.insertText(text)
        try await wait("typing \(text)") { self.field?.text == text }
        field?.resignFirstResponder()                                                   // the keyboard away
    }

    func receive(_ link: AresiumURL) { cover.receive(link, in: store) }

    struct TookTooLong: Error { let what: String }

    func wait(_ what: String, _ condition: () -> Bool) async throws {
        let start = ContinuousClock.now
        while !condition() {
            guard ContinuousClock.now - start < .seconds(10) else { throw TookTooLong(what: what) }
            try await Task.sleep(for: .milliseconds(4))
        }
    }
}

/// SwiftUI makes its controls known only while something reads them, as VoiceOver or a UI test does.
private enum Accessibility {
    static let turnOn: Void = {
        typealias Switch = @convention(c) (Int32) -> Void
        guard let library = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW),
              let symbol = dlsym(library, "_AXSSetAutomationEnabled") else { return }
        unsafeBitCast(symbol, to: Switch.self)(1)
    }()
}
