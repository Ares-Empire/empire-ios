import SwiftUI

// Where the start screen's lists stand, for the chooser (brief 390): the card of the layout in use stands at the same place,
// so the screen shrinks into it and grows back out of it without a jump.

/// Only kept here, so nothing is drawn again while a list scrolls. Numbers has one list, kept under expenses.
@MainActor final class StartScroll {
    private var offsets: [DashboardSide: CGFloat] = [:]

    subscript(side: DashboardSide) -> CGFloat {
        get { offsets[side] ?? 0 }
        set { offsets[side] = newValue }
    }

    /// Another layout starts at the top.
    func reset() { offsets = [:] }
}

/// What a start screen does with it.
enum StartRest {
    /// The tour and tests: no chooser reads it.
    case unkept
    /// The person's start screen.
    case keeps(StartScroll)
    /// A card of the chooser: its lists stand where these say (nil: at the top), and it never writes.
    case picture(StartScroll?, in: LayoutChooser)

    var kept: StartScroll? {
        if case let .keeps(scroll) = self { return scroll }
        return nil
    }

    var isPicture: Bool {
        if case .picture = self { return true }
        return false
    }

    fileprivate func shownAt(_ side: DashboardSide) -> CGFloat {
        if case let .picture(scroll?, _) = self { return scroll[side] }
        return 0
    }
}

extension View {
    /// A start screen's list, whose `position` this moves on a card of the chooser.
    func rests(_ rest: StartRest, on side: DashboardSide, position: Binding<ScrollPosition>) -> some View {
        modifier(ListRest(rest: rest, side: side, position: position))
    }
}

private struct ListRest: ViewModifier {
    let rest: StartRest
    let side: DashboardSide
    @Binding var position: ScrollPosition

    func body(content: Content) -> some View {
        content
            // From the list itself: a page lined up with the one beside it (`GraphMotion.follow`) tells no scroll's end.
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                rest.kept == nil ? 0 : GraphMotion.offset(geometry)
            } action: { _, offset in
                rest.kept?[side] = offset
            }
            // As soon as the list is laid out far enough: in its first pass it is as short as the screen.
            .onScrollGeometryChange(for: Bool.self) { geometry in
                let end = geometry.contentSize.height + geometry.contentInsets.bottom - geometry.containerSize.height
                return end >= rest.shownAt(side) - 0.5
            } action: { _, reaches in
                let offset = rest.shownAt(side)
                if reaches, offset > 0 { position.scrollTo(y: offset) }
            }
    }
}

/// Cuts a card's page off where the pager of the start screen does, above the home indicator. In the chooser's row the card's
/// own round edge lies right on that line, and two clips crossing there would be drawn through a mask with every frame; so it
/// is off while the cards stand in their row, where it cuts nothing.
struct PagerCut: ViewModifier {
    let chooser: LayoutChooser

    func body(content: Content) -> some View { content.clipShape(Cut(off: chooser.standsInRow)) }

    nonisolated private struct Cut: Shape {
        let off: Bool
        func path(in rect: CGRect) -> Path { Path(off ? rect.insetBy(dx: -1000, dy: -1000) : rect) }
    }
}
