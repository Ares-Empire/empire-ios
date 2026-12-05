import Observation
import SwiftUI

// The chooser of the dashboard's layouts (brief 390, owner, 2026-12-04: picked as an iPhone wallpaper is, hold, swipe, use).
// The start screens lie in a row, in the order of `DashboardLayout.allCases`, and the chooser is how near they are looked at:
// with `zoom` 0 the one in the middle fills the screen, with 1 they all stand small beside each other. Opening, swiping and
// using one only move those two numbers, so one motion can take over from another. Where each card stands then is
// `CardRow` (pure, so tests pin it); the look is `Screens/LayoutChooserScreen.swift`.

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
    /// Where the row stands, in cards: 0 is the first in the middle. In a motion that is where it goes to (`shown`).
    var position: CGFloat
    var zoom: CGFloat
    /// The row as it is drawn, also halfway through a motion: where a finger takes it. Written with each frame, read by no view.
    @ObservationIgnored var shown: CGFloat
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
        shown = Self.place(of: inUse)
        zoom = 1
    }

    static func place(of layout: DashboardLayout) -> CGFloat {
        CGFloat(DashboardLayout.allCases.firstIndex(of: layout) ?? 0)
    }

    /// The row moved by a finger, or to rest at a card.
    func move(to position: CGFloat) {
        self.position = position
        let nearest = DashboardLayout.allCases[CardRow.nearest(to: position)]
        if nearest != middle { middle = nearest }
    }

    /// Whether the card in the middle is used by a tap: the one in use is only gone back to.
    var changes: Bool { middle != inUse }

    func begin() { if phase == .preparing { phase = .choosing } }

    /// The way into the row is over.
    func stand() { if phase == .choosing { standsInRow = true } }

    /// No motion is under way (to a few points).
    var rests: Bool { standsInRow && abs(shown - position) < 0.04 }

    /// The card a tap at `point` meets. Only while they rest in their row: in a motion it may be meant for one that is
    /// elsewhere by now.
    func card(at point: CGPoint, in row: CardRow) -> DashboardLayout? {
        guard rests else { return nil }
        return row.card(at: point, position: position).map { DashboardLayout.allCases[$0] }
    }

    /// On its way out, with the layout to put in use or without one. Once: a second tap then changes nothing.
    func leave(with layout: DashboardLayout? = nil) -> Bool {
        guard phase == .choosing else { return false }
        phase = .leaving
        standsInRow = false
        taken = layout
        return true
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
    /// `-layoutsZoom <0…1>` it stands still there, as halfway through a swipe, opening or using one.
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
    /// How little turns the row (owner, 2026-12-05): a light flick, in cards a second, or a quarter of the way to the next card.
    static let flick: CGFloat = 0.4
    static let enough: CGFloat = 0.25
    /// How far a finger goes before the row goes with it, and how far one may go that only taps (points).
    static let moves: CGFloat = 5
    static let trembles: CGFloat = 10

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
        func between(_ screen: CGFloat, _ row: CGFloat) -> CGFloat { screen + (row - screen) * zoom }
        let scale = between(1, self.scale)
        // The gap grows and shrinks with the cards, so the row only comes nearer or goes away.
        let pitch = scale / self.scale * self.pitch
        return Pose(center: CGPoint(x: screen.width / 2 + (CGFloat(index) - position) * pitch,
                                    y: between(screen.height / 2, room.midY)),
                    scale: scale, cut: Cut(top: between(0, top), bottom: between(0, bottom)),
                    // At once nearly as round as in the row: the display's own corners hide it while the card is as large.
                    radius: Self.radius / self.scale * min(1, max(0, zoom * 8)))
    }

    // MARK: the finger

    static func nearest(to position: CGFloat) -> Int { Int(min(max(position.rounded(), 0), CGFloat(count - 1))) }

    /// The row while a finger has moved `distance` sideways since it stood at `start`: along with the finger, and past its
    /// ends ever less.
    func position(from start: CGFloat, draggedBy distance: CGFloat) -> CGFloat {
        let free = start - distance / pitch, last = CGFloat(Self.count - 1)
        func resisted(_ beyond: CGFloat) -> CGFloat { (1 - 1 / (beyond * 0.55 + 1)) }
        if free < 0 { return -resisted(-free) }
        if free > last { return last + resisted(free - last) }
        return free
    }

    /// The card the row comes to rest at once the finger lifts with a sideways speed (points a second, right is positive).
    /// A flick goes on to the next card in its direction, counted from `goal`, the card the row stood at or was on its way to
    /// when the finger took it at `start`; so two quick flicks are two cards. Without one, `enough` of the way to a card is.
    func rest(at position: CGFloat, velocity: CGFloat, start: CGFloat, goal: CGFloat) -> Int {
        let speed = -velocity / pitch, way = position - start
        guard abs(speed) > Self.flick else {
            if way == 0 { return Self.nearest(to: position) }
            return Self.nearest(to: way > 0 ? (position + 1 - Self.enough).rounded(.down)
                                            : (position - 1 + Self.enough).rounded(.up))
        }
        // Back again before lifting: to the card on that side of the finger.
        let onward = way * speed > 0
        if speed > 0 { return Self.nearest(to: onward ? max(position.rounded(.up), goal + 1) : position.rounded(.up)) }
        return Self.nearest(to: onward ? min(position.rounded(.down), goal - 1) : position.rounded(.down))
    }

    /// The card under a tap, at rest.
    func card(at point: CGPoint, position: CGFloat) -> Int? {
        (0..<Self.count).first { index in
            let center = pose(index, position: position, zoom: 1).center
            return abs(point.x - center.x) <= card.width / 2 && abs(point.y - center.y) <= card.height / 2
        }
    }
}
