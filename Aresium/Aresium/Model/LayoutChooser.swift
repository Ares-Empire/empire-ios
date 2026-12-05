import Observation
import SwiftUI

// The chooser of the dashboard's layouts (brief 390, owner, 2026-12-04: picked as an iPhone wallpaper is, hold, swipe, use).
// The start screens lie in a row, in the order of `DashboardLayout.allCases`, and the chooser is how near they are looked at:
// with `zoom` 0 the one in the middle fills the screen, with 1 they all stand small beside each other. The row is a scroll
// view of the system's (brief 392): a finger moves it and it comes to rest as any iPhone scroll view pages, and `position`
// only follows it. Where each card stands is `CardRow` (pure, so tests pin it); the look is `Screens/LayoutChooserScreen.swift`.

@MainActor @Observable
final class LayoutChooser: Identifiable {
    /// What it was opened from, and what is open under it.
    enum Origin { case start, settings }
    enum Phase {
        /// The cards are laid out, out of sight.
        case preparing
        case choosing
        /// On its way back to the screen it was opened from, or to the one just put in use: it takes nothing more.
        case leaving
    }

    let origin: Origin
    /// The layout in use when it opened.
    let inUse: DashboardLayout
    /// A start screen lies under it, for a card to grow into: not while Aresium has no payments (from Settings).
    let hasStart: Bool
    private(set) var phase = Phase.preparing
    /// The cards are as small as they get, so nothing under their lower edge shows (`PagerCut`).
    private(set) var standsInRow = false
    /// Where the row stands, in cards: 0 is the first in the middle. Its scroll view says so with each frame it moves.
    private(set) var position: CGFloat
    /// Where the row's scroll view is taken: to the card in use as it opens, to another by a tap or VoiceOver. A finger moves
    /// it by itself. Kept here and read by no view, so the scroll view's own changes to it look at nothing again.
    var scroll: ScrollPosition
    /// Whether the row's scroll view moves, under a finger or by itself (its phase isn't idle). Read by no view.
    var scrolling = false
    var zoom: CGFloat
    /// On its way out the row is drawn this many cards on from where its scroll view comes to rest, so that it comes to the
    /// card it leaves for in the same motion as it grows into the screen.
    var drift: CGFloat = 0
    /// The whole chooser: it fades where it doesn't zoom.
    var opacity = 0.0
    /// The card nearest to the middle; kept by itself, as the position changes with every move of the finger.
    private(set) var middle: DashboardLayout
    /// The layout a tap has taken, until it is put in use (`DashboardCover.putInUse`).
    @ObservationIgnored private var taken: DashboardLayout?

    init(origin: Origin, inUse: DashboardLayout, hasStart: Bool = true) {
        self.origin = origin
        self.inUse = inUse
        self.hasStart = hasStart
        middle = inUse
        position = Self.place(of: inUse)
        scroll = ScrollPosition(id: inUse, anchor: .center)
        zoom = 1
    }

    static func place(of layout: DashboardLayout) -> CGFloat {
        CGFloat(DashboardLayout.allCases.firstIndex(of: layout) ?? 0)
    }

    /// Where the row's scroll view has it now.
    func move(to position: CGFloat) {
        self.position = position
        let nearest = DashboardLayout.allCases[CardRow.nearest(to: position)]
        if nearest != middle { middle = nearest }
    }

    /// Whether the card in the middle is used by a tap: the one in use is only gone back to.
    var changes: Bool { middle != inUse }

    func begin() { if phase == .preparing { phase = .choosing } }

    /// The way into the row is over: from now on a tap on a card counts.
    func stand() { if phase == .choosing { standsInRow = true } }

    /// On its way out, with the layout to put in use or without one. Once: a second tap then changes nothing.
    func leave(with layout: DashboardLayout? = nil) -> Bool {
        guard phase == .choosing else { return false }
        phase = .leaving
        standsInRow = false
        taken = layout
        return true
    }

    /// How far the row has to drift to bring `layout` to the middle, from where its scroll view comes to rest: where it
    /// stands, or, while it moves, `resting` (where its glide ends: `CardRow.resting`). The scroll view isn't stopped: taken
    /// somewhere mid-glide, it went back to the card the glide started from.
    func drift(to layout: DashboardLayout, resting: CGFloat?) -> CGFloat {
        Self.place(of: layout) - (scrolling ? resting ?? position : position)
    }

    /// The layout to put in use, the first time it is asked for.
    func takenOnce() -> DashboardLayout? {
        defer { taken = nil }
        return taken
    }

    /// Something from outside leads away from it: it takes nothing more, also if it is only just opening.
    func giveWay() { phase = .leaving }
}

#if DEBUG
extension LayoutChooser {
    /// Screenshots: `-openLayouts start|settings` opens the chooser (`ContentView`); with `-layoutsAt <0…2>` (the row) or
    /// `-layoutsZoom <0…1>` it stands still there, as halfway through a swipe, opening or using one. The screen then scrolls
    /// its row to `position`.
    func showsFrozen() -> Bool {
        let place = LaunchArguments.value("-layoutsAt").flatMap(Double.init)
        let near = LaunchArguments.value("-layoutsZoom").flatMap(Double.init)
        guard place != nil || near != nil else { return false }
        if let place { move(to: place) }
        zoom = near ?? 1
        opacity = 1
        begin()
        if zoom == 1 { stand() }
        return true
    }
}
#endif

/// Where the chooser's cards stand on the screen. Each card is the whole start screen, shrunk; in the row it shows without the
/// strips under the status bar and the home indicator.
nonisolated struct CardRow: Equatable {
    let screen: CGSize
    /// The screen's safe area, top and bottom.
    let top: CGFloat
    let bottom: CGFloat
    /// The room for the cards between the chooser's words, in the screen's coordinates.
    let room: CGRect

    static let count = DashboardLayout.allCases.count
    /// The draft's size: a little of the next card shows beside the middle one.
    static let largest: CGFloat = 0.643
    static let gap: CGFloat = 19
    static let radius: CGFloat = 35

    /// A card in the row: what it shows of the screen, and how small.
    var window: CGFloat { screen.height - top - bottom }
    var scale: CGFloat { window > 0 ? min(Self.largest, max(0.1, room.height / window)) : Self.largest }
    var card: CGSize { CGSize(width: screen.width * scale, height: window * scale) }
    /// From one card's middle to the next one's, in the row.
    var pitch: CGFloat { card.width + Self.gap }

    /// The strips of the start screen a card leaves out, before it is shrunk.
    struct Cut: Equatable {
        var top: CGFloat
        var bottom: CGFloat
    }

    struct Pose: Equatable {
        /// The middle of what it shows, on the screen.
        var center: CGPoint
        var scale: CGFloat
        var cut: Cut
        /// Its corners' radius, before it is shrunk.
        var radius: CGFloat
    }

    func pose(_ index: Int, position: CGFloat, zoom: CGFloat) -> Pose {
        let scale = between(1, self.scale, zoom)
        // The gap grows and shrinks with the cards, so the row only comes nearer or goes away.
        let pitch = scale / self.scale * self.pitch
        return Pose(center: CGPoint(x: screen.width / 2 + (CGFloat(index) - position) * pitch,
                                    y: between(screen.height / 2, room.midY, zoom)),
                    scale: scale, cut: cut(zoom: zoom), radius: radius(zoom: zoom))
    }

    /// What a card leaves out of its start screen, and how round it is, as near as it is looked at.
    func cut(zoom: CGFloat) -> Cut { Cut(top: between(0, top, zoom), bottom: between(0, bottom, zoom)) }
    /// At once nearly as round as in the row: the display's own corners hide it while the card is as large.
    func radius(zoom: CGFloat) -> CGFloat { Self.radius / scale * min(1, max(0, zoom * 8)) }

    /// The start screen's own points where a pose draws them.
    func placing(_ pose: Pose) -> CGAffineTransform {
        let middle = CGPoint(x: screen.width / 2, y: (pose.cut.top + screen.height - pose.cut.bottom) / 2)
        return CGAffineTransform(a: pose.scale, b: 0, c: 0, d: pose.scale,
                                 tx: pose.center.x - middle.x * pose.scale, ty: pose.center.y - middle.y * pose.scale)
    }

    private func between(_ screen: CGFloat, _ row: CGFloat, _ zoom: CGFloat) -> CGFloat { screen + (row - screen) * zoom }

    // MARK: the scroll view

    /// The row as its scroll view lays it out: each card in a frame of `card`'s size, `gap` apart, with `margin` before the
    /// first and after the last, so that each of them can stand in the middle. A card's start screen lies in its frame as
    /// `inCard` says, and the scroll view stands across the screen, as high as a card, around `room`'s middle.
    var margin: CGFloat { (screen.width - card.width) / 2 }
    var inCard: Pose {
        Pose(center: CGPoint(x: card.width / 2, y: card.height / 2), scale: scale, cut: cut(zoom: 1), radius: radius(zoom: 1))
    }
    var scrollFrame: CGRect { CGRect(x: 0, y: room.midY - card.height / 2, width: screen.width, height: card.height) }

    /// The scroll view and each card in it are drawn from whole pixels (`pixels` a point), up to half a pixel from where the
    /// row has them. A card's start screen is drawn back by this much, so that grown into the screen it lies on the screen's
    /// own pixels, and the screen that takes over from it at the end of a motion doesn't shift.
    func unrounded(_ index: Int, pixels: CGFloat) -> CGSize {
        func off(_ point: CGFloat) -> CGFloat { point - (point * pixels).rounded() / pixels }
        return CGSize(width: off(CGFloat(index) * pitch), height: off(scrollFrame.minY))
    }

    /// The scroll view's content offset with the row at `position` (in cards), and the position at an offset.
    func offset(at position: CGFloat) -> CGFloat { position * pitch - margin }
    func position(at offset: CGFloat) -> CGFloat { (offset + margin) / pitch }
    /// Where the scroll view comes to rest at a card, in cards: UIKit leaves its offset on whole pixels (`pixels` a point).
    func resting(at card: CGFloat, pixels: CGFloat) -> CGFloat { position(at: (offset(at: card) * pixels).rounded() / pixels) }

    /// The row at `zoom`, from the row at 1 (on the screen): scaled about the middle and moved up or down. Only each card's
    /// cut and corners change besides (`cut(zoom:)`, `radius(zoom:)`). With a `drift` it is drawn that many cards on.
    func lift(zoom: CGFloat, drift: CGFloat = 0) -> CGAffineTransform {
        let scale = between(1, self.scale, zoom), grown = scale / self.scale
        // The start screen's middle, which its cut moves within the card, goes where `pose` puts it.
        let down = between(screen.height / 2, room.midY, zoom) - room.midY + (bottom - top) / 2 * scale * (zoom - 1)
        return CGAffineTransform(translationX: -screen.width / 2 - drift * pitch, y: -room.midY)
            .concatenating(CGAffineTransform(scaleX: grown, y: grown))
            .concatenating(CGAffineTransform(translationX: screen.width / 2, y: room.midY + down))
    }

    static func nearest(to position: CGFloat) -> Int { Int(min(max(position.rounded(), 0), CGFloat(count - 1))) }
}
