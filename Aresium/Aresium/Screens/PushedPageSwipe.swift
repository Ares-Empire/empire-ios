import SwiftUI
import UIKit

nonisolated enum PushedPageSwipe {
    /// Leave room for UIKit's pop gestures to take a touch at the left edge before a page pan can begin.
    static let backEdge: CGFloat = 20

    /// A touch that starts this close to the window's left edge is the back swipe's, never the pages'.
    static func leavesToBackSwipe(startX: CGFloat) -> Bool { startX <= backEdge }

    static func begins(dx: CGFloat, dy: CGFloat, second: Bool) -> Bool {
        // Take leftward drags on page two as well, so they cannot fall through as a tap on a row.
        abs(dx) > abs(dy) && (second || dx < 0)
    }

    static func offset(_ translation: CGFloat, width: CGFloat, second: Bool) -> CGFloat {
        second ? min(max(translation, 0), width) : max(min(translation, 0), -width)
    }

    /// Where the pages stand while a finger drags them, 0 (the first page) to 1 (the second), as `PageTurn` has it.
    static func position(shown: Int, drag: CGFloat, width: CGFloat) -> CGFloat {
        guard width > 0 else { return CGFloat(shown) }
        return min(max(CGFloat(shown) - drag / width, 0), 1)
    }

    static func turns(_ translation: CGFloat, velocity: CGFloat, width: CGFloat, second: Bool) -> Bool {
        guard width > 0, (second ? translation : -translation) > 0 else { return false }
        let projected = translation + velocity * 0.18
        return (second ? projected : -projected) > width / 3
    }
}

struct PushedPagePan: UIGestureRecognizerRepresentable {
    let enabled: Bool
    let second: Bool
    let changed: (CGFloat) -> Void
    let ended: (CGFloat?, CGFloat) -> Void

    func makeUIGestureRecognizer(context: Context) -> PushedPageRecognizer {
        let recognizer = PushedPageRecognizer()
        recognizer.maximumNumberOfTouches = 1
        return recognizer
    }

    func updateUIGestureRecognizer(_ recognizer: PushedPageRecognizer, context: Context) {
        recognizer.second = second
        recognizer.isEnabled = enabled
    }

    func handleUIGestureRecognizerAction(_ recognizer: PushedPageRecognizer, context: Context) {
        // The pages move under the finger. Use the fixed window for translation and velocity.
        let translation = recognizer.translation(in: nil).x
        switch recognizer.state {
        case .began, .changed: changed(translation)
        case .ended: ended(translation, recognizer.velocity(in: nil).x)
        case .cancelled: ended(nil, 0)
        default: break
        }
    }
}

/// Decide before UIKit begins a pan, as with `RowSwipeRecognizer`, so vertical scrolls and holds keep their touches.
/// The edge pop wins outright. The content pop waits for this pan, which fails early for a right swipe on page one.
final class PushedPageRecognizer: UIPanGestureRecognizer {
    var second = false
    private var start: CGPoint?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if start == nil { start = touches.first?.location(in: nil) }
        super.touchesBegan(touches, with: event)
        // The content pop can handle edge touches too. Yield on touch-down so it can back up the edge
        // recognizer even when UIKit's edge recognizer does not compete with this pan.
        if let start, PushedPageSwipe.leavesToBackSwipe(startX: start.x) { state = .failed }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        if state == .possible, let start, let point = touches.first?.location(in: nil) {
            let dx = point.x - start.x, dy = point.y - start.y
            if hypot(dx, dy) >= 6, !PushedPageSwipe.begins(dx: dx, dy: dy, second: second) {
                state = .failed
                return
            }
        }
        super.touchesMoved(touches, with: event)
    }

    override func reset() {
        super.reset()
        start = nil
    }

    override func shouldRequireFailure(of other: UIGestureRecognizer) -> Bool {
        other === navigation?.interactivePopGestureRecognizer || super.shouldRequireFailure(of: other)
    }

    override func shouldBeRequiredToFail(by other: UIGestureRecognizer) -> Bool {
        other === navigation?.interactiveContentPopGestureRecognizer || super.shouldBeRequiredToFail(by: other)
    }

    private var navigation: UINavigationController? {
        var responder: UIResponder? = view
        while let current = responder {
            if let controller = current as? UIViewController, let navigation = controller.navigationController {
                return navigation
            }
            responder = current.next
        }
        return nil
    }
}
