import SwiftUI
import UIKit

// The chooser of the dashboard's layouts (brief 390): what it is and how it moves is `Model/LayoutChooser.swift`.
//
// The cards are the start screens themselves at their full size, shrunk as they are drawn, so they can't differ from what is
// used. A card's content is laid out once; the row is a horizontal scroll view of the system's (brief 392), which moves the
// cards' layers as a finger does, and opening and leaving scale the whole row (`RowZoom`): nothing in a card is drawn again
// while it scrolls. The card of the layout in use stands exactly as the start screen under it (its side, month and how far it
// is scrolled), so over it nothing is seen to appear or go.

struct LayoutChooserScreen<Card: View>: View {
    let chooser: LayoutChooser
    let palette: Palette
    /// Puts the layout a tap took (`LayoutChooser.leave`) in use, under the chooser.
    let use: () -> Void
    /// Takes the chooser away at once: what is under it now looks as it does, or it has faded.
    let close: () -> Void
    /// A layout's start screen, with its wall.
    @ViewBuilder let card: (DashboardLayout) -> Card
    /// The room for the cards between the words, on the screen.
    @State private var room: CGRect?
    /// The row as it was last laid out, for the scroll view's offsets.
    @State private var placed: CardRow?
    /// Reduce Motion: the layout put in use, fading in at full size.
    @State private var taken: DashboardLayout?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var pixels

    var body: some View {
        GeometryReader { geometry in
            let insets = geometry.safeAreaInsets
            let screen = CGSize(width: geometry.size.width, height: geometry.size.height + insets.top + insets.bottom)
            let row = room.map { CardRow(screen: screen, top: insets.top, bottom: insets.bottom, room: $0) }
            ZStack {
                palette.chooserBackdrop
                controls.padding(.top, insets.top).padding(.bottom, insets.bottom)
                if let row {
                    cards(row)
                    if let taken { whole(taken, row: row).transition(.opacity) }
                }
            }
            .frame(width: screen.width, height: screen.height)
            .ignoresSafeArea()
            .onChange(of: row, initial: true) { _, row in placed = row }
        }
        .modifier(ChooserOpacity(chooser: chooser))
        .foregroundStyle(palette.ink)
        .accessibilityAction(.escape, cancel)
        .task { await open() }
    }

    /// A start screen at full size, with the safe area it has in its own place. It takes no touches and isn't read.
    private func whole(_ layout: DashboardLayout, row: CardRow) -> some View {
        card(layout)
            .safeAreaPadding(.top, row.top).safeAreaPadding(.bottom, row.bottom)
            .frame(width: row.screen.width, height: row.screen.height)
            .scrollIndicators(.hidden)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    // MARK: the row

    /// The cards in a scroll view of the system's: it follows the finger, comes to rest at a card, one a swipe however hard
    /// the flick, and bounces at both ends, as the wallpapers on the iPhone's lock screen (owner, 2026-12-05). It covers the
    /// whole row, the cards at the sides too, and tells taps from swipes itself: a swipe cancels a card's tap.
    private func cards(_ row: CardRow) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: CardRow.gap) {
                ForEach(DashboardLayout.allCases) { layout in
                    whole(layout, row: row)
                        .modifier(CardZoom(chooser: chooser, row: row, layout: layout, palette: palette))
                        // A tap, not a button: a button also takes a finger that moved up or down over the card and was
                        // lifted there, as the row doesn't scroll that way. A tap fails once the finger moves.
                        .contentShape(Rectangle())
                        .onTapGesture { tap(layout) }
                        .id(layout)
                }
            }
            .scrollTargetLayout()
        }
        .scrollPosition(Bindable(chooser).scroll, anchor: .center)
        .scrollTargetBehavior(.viewAligned(limitBehavior: .alwaysByOne))
        .contentMargins(.horizontal, row.margin, for: .scrollContent)
        .scrollIndicators(.hidden)
        // The cards' shadows, and their strips above and below as they grow into the screen.
        .scrollClipDisabled()
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            row.position(at: geometry.contentOffset.x)
        } action: { _, position in
            chooser.move(to: position)
        }
        .onScrollPhaseChange { _, phase in chooser.scrolling = phase.isScrolling }
        .accessibilityHidden(true)                  // VoiceOver adjusts the cards as one (`SpokenCards`)
        .frame(width: row.scrollFrame.width, height: row.scrollFrame.height)
        .position(x: row.scrollFrame.midX, y: row.scrollFrame.midY)
        .modifier(RowZoom(chooser: chooser, row: row))
    }

    // MARK: the words

    private var controls: some View {
        VStack(spacing: 0) {
            HeaderLayout(spacing: 10) {
                Button(action: cancel) {
                    Text("Cancel").font(AppFont.text(16)).foregroundStyle(palette.ink).lineLimit(1)
                        .padding(.horizontal, 17).frame(minHeight: 41)
                        .background { Capsule().fill(palette.chooserButton).overlay { Capsule().strokeBorder(palette.line) } }
                        .minimumTapArea()
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("cancelLayout")
                Text("Layout").font(AppFont.text(17, weight: .bold)).lineLimit(1).accessibilityAddTraits(.isHeader)
                Color.clear.frame(width: 0, height: 0)
            }
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .padding(.horizontal, 14).padding(.top, 8)
            Color.clear
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { room = $0 }
                .modifier(SpokenCards(chooser: chooser, turn: { turn(to: $0) }, use: useMiddle))
                .padding(.top, 34)
            // Up to a size that leaves the cards room to be told apart: they are what is chosen from.
            Group {
                ChooserWords(chooser: chooser, palette: palette).padding(.top, 18)
                UseButton(chooser: chooser, palette: palette, use: useMiddle).padding(.top, 22).padding(.bottom, 22)
            }
            .padding(.horizontal, 14)
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        }
        .modifier(FadesWithZoom(chooser: chooser))
    }

    // MARK: taps

    /// A tap on a card: the one in the middle is used, one at a side comes to the middle. Not while the row is still growing
    /// out of the screen, nor on its way out.
    private func tap(_ layout: DashboardLayout) {
        guard chooser.standsInRow else { return }
        if layout == chooser.middle { useMiddle() } else { turn(to: layout) }
    }

    /// Another card to the middle, by a tap on it or VoiceOver's swipe up and down.
    private func turn(to layout: DashboardLayout) {
        guard chooser.phase == .choosing else { return }
        withAnimation(reduceMotion ? nil : ChooserMotion.turn) { chooser.scroll.scrollTo(id: layout, anchor: .center) }
    }

    // MARK: opening and leaving

    private func open() async {
        guard chooser.phase == .preparing else { return }
        // Lists and graphs measure themselves in their first passes; until then the chooser isn't seen.
        await ChooserMotion.settle()
        guard chooser.phase == .preparing else { return }              // something from outside came first
        #if DEBUG
        if chooser.showsFrozen() {
            if let placed { chooser.scroll.scrollTo(x: placed.offset(at: chooser.position)) }
            return
        }
        #endif
        if chooser.origin == .start, !reduceMotion {
            chooser.zoom = 0
            chooser.opacity = 1
            await ChooserMotion.settle()
            chooser.begin()
            withAnimation(ChooserMotion.away) { chooser.zoom = 1 } completion: { chooser.stand() }
        } else {
            chooser.begin()
            chooser.stand()
            withAnimation(ChooserMotion.fade) { chooser.opacity = 1 }
        }
    }

    /// Back to where it was opened from, with everything as it was.
    private func cancel() {
        guard chooser.leave() else { return }
        if chooser.origin == .start, !reduceMotion {
            grow(into: chooser.inUse) { close() }
        } else {
            withAnimation(ChooserMotion.fade) { chooser.opacity = 0 } completion: { close() }
        }
    }

    /// The card in the middle grows into the screen; then its layout is put in use under it, and the chooser goes.
    private func useMiddle() {
        guard chooser.changes else { return cancel() }
        let layout = chooser.middle
        guard chooser.leave(with: layout) else { return }
        if !chooser.hasStart {
            use()
            withAnimation(ChooserMotion.fade) { chooser.opacity = 0 } completion: { close() }
        } else if reduceMotion {
            withAnimation(ChooserMotion.fade) { taken = layout } completion: { finish() }
        } else {
            grow(into: layout) { finish() }
        }
    }

    /// The row grows until `layout`'s card is the screen, coming to it in the same motion: it drifts from where its scroll view
    /// comes to rest, which goes on gliding if it still does (to the card it has said, `scroll`).
    private func grow(into layout: DashboardLayout, then end: @escaping () -> Void) {
        let glide = chooser.scroll.viewID(type: DashboardLayout.self)
        let resting = glide.flatMap { glide in placed?.resting(at: LayoutChooser.place(of: glide), pixels: pixels) }
        withAnimation(ChooserMotion.near) {
            chooser.drift = chooser.drift(to: layout, resting: resting)
            chooser.zoom = 0
        } completion: { end() }
    }

    private func finish() {
        use()
        Task {
            await ChooserMotion.settle()
            await ChooserMotion.settle()
            close()
        }
    }
}

// MARK: - the motions

enum ChooserMotion {
    /// From the screen into the row: a little livelier than the way back, which ends exactly on the screen.
    static var away: Animation { slowed(.spring(duration: 0.5, bounce: 0.14)) }
    static var near: Animation { slowed(.timingCurve(0.3, 0.68, 0.06, 1, duration: 0.42)) }
    static var turn: Animation { slowed(.spring(duration: 0.55, bounce: 0.06)) }
    static var fade: Animation { slowed(.easeOut(duration: 0.22)) }
    /// The words and the button as another card comes to the middle.
    static let words = Animation.easeOut(duration: 0.16)

    /// A spring ends where it is nearly there, by the size of what it moves: the zoom (0…1) and the drift (in cards) are so
    /// small that its last step would be seen. Larger, they end within a tenth of a point.
    nonisolated static let fine: CGFloat = 1000

    /// Two frames: what was just laid out has measured itself and is on the screen.
    static func settle() async { try? await Task.sleep(for: .milliseconds(34)) }

    /// Frame strips of the motions: `-chooserSlow <times>` stretches them.
    private static func slowed(_ animation: Animation) -> Animation {
        #if DEBUG
        if let times = LaunchArguments.value("-chooserSlow").flatMap(Double.init), times > 0 { return animation.speed(1 / times) }
        #endif
        return animation
    }
}

// MARK: - the cards

/// A card in the row: its start screen shrunk into the card's frame, cut and rounded as near as the row is looked at. Only this
/// reads the zoom, and nothing reads where the row is scrolled: neither moves the start screen's own views.
private struct CardZoom: ViewModifier {
    let chooser: LayoutChooser
    let row: CardRow
    let layout: DashboardLayout
    let palette: Palette
    @Environment(\.displayScale) private var pixels

    func body(content: Content) -> some View {
        let unrounded = row.unrounded(Int(LayoutChooser.place(of: layout)), pixels: pixels)
        content.modifier(CardWindowing(row: row, zoom: chooser.zoom, unrounded: unrounded, palette: palette))
    }
}

private struct CardWindowing: ViewModifier, Animatable {
    let row: CardRow
    var zoom: CGFloat
    let unrounded: CGSize
    let palette: Palette

    var animatableData: CGFloat {
        get { zoom * ChooserMotion.fine }
        set { zoom = newValue / ChooserMotion.fine }
    }

    func body(content: Content) -> some View {
        let window = CardWindow(cut: row.cut(zoom: zoom), radius: row.radius(zoom: zoom))
        let edge = min(1, max(0, zoom * 4)), point = 1 / row.scale
        content
            .clipShape(window)
            // The shadow is the surface's own, under the card: never one around the content (CLAUDE.md → The look).
            .background {
                window.fill(palette.background.shadow(.drop(color: palette.chooserShadow, radius: 24 * point, y: 14 * point)))
                    .opacity(edge)
            }
            .overlay { window.strokeBorder(palette.chooserEdge, lineWidth: point).opacity(edge) }
            .modifier(CardPlace(placing: row.placing(row.inCard)
                .concatenating(CGAffineTransform(translationX: unrounded.width, y: unrounded.height))).ignoredByLayout())
            .frame(width: row.card.width, height: row.card.height, alignment: .topLeading)
    }
}

/// The row as near as it is looked at: at 1 as the scroll view lays it out, nearer scaled about the screen's middle and moved
/// up or down (`CardRow.lift`). The scroll view takes no finger while the chooser opens or leaves, but a glide goes on to its
/// card (`grow`).
private struct RowZoom: ViewModifier {
    let chooser: LayoutChooser
    let row: CardRow

    func body(content: Content) -> some View {
        content.modifier(RowLift(row: row, zoom: chooser.zoom, drift: chooser.drift)).allowsHitTesting(chooser.phase == .choosing)
    }
}

private struct RowLift: ViewModifier, Animatable {
    let row: CardRow
    var zoom: CGFloat
    var drift: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(zoom * ChooserMotion.fine, drift * ChooserMotion.fine) }
        set { (zoom, drift) = (newValue.first / ChooserMotion.fine, newValue.second / ChooserMotion.fine) }
    }

    func body(content: Content) -> some View {
        content.modifier(CardPlace(placing: row.lift(zoom: zoom, drift: drift)).ignoredByLayout())
    }
}

/// Moves and shrinks what is drawn, and only that: to its content the card stays where the start screen is, so a frame of a
/// motion lays nothing out (the lists and the safe area would look where they are with each one).
nonisolated private struct CardPlace: GeometryEffect {
    let placing: CGAffineTransform

    func effectValue(size: CGSize) -> ProjectionTransform { ProjectionTransform(placing) }
}


/// The part of a start screen its card shows.
nonisolated private struct CardWindow: InsettableShape {
    let cut: CardRow.Cut
    let radius: CGFloat
    var inset: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let shown = CGRect(x: rect.minX, y: rect.minY + cut.top, width: rect.width,
                           height: max(0, rect.height - cut.top - cut.bottom)).insetBy(dx: inset, dy: inset)
        return Path(roundedRect: shown, cornerRadius: max(0, radius - inset), style: .continuous)
    }

    func inset(by amount: CGFloat) -> CardWindow { CardWindow(cut: cut, radius: radius, inset: inset + amount) }
}

// MARK: - the pieces around them

private struct ChooserOpacity: ViewModifier {
    let chooser: LayoutChooser
    func body(content: Content) -> some View { content.opacity(chooser.opacity) }
}

/// The words come as the cards reach their row and go first on the way back.
private struct FadesWithZoom: ViewModifier {
    let chooser: LayoutChooser
    func body(content: Content) -> some View {
        content.opacity(chooser.zoom).allowsHitTesting(chooser.phase == .choosing)
    }
}

/// The dots, going along with the row, and the middle card's name and line.
private struct ChooserWords: View {
    let chooser: LayoutChooser
    let palette: Palette

    var body: some View {
        VStack(spacing: 14) {
            Dots(position: chooser.position, palette: palette)
            // All three in their places, so a line that needs two lines moves nothing.
            ZStack(alignment: .top) {
                ForEach(DashboardLayout.allCases) { layout in
                    VStack(spacing: 5) {
                        Text(verbatim: layout.name()).font(AppFont.text(22, weight: .bold)).foregroundStyle(palette.ink)
                        Text(verbatim: layout.line()).font(AppFont.text(15.5)).foregroundStyle(palette.secondary)
                    }
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .opacity(layout == chooser.middle ? 1 : 0)
                }
            }
            .frame(maxWidth: .infinity)
            .animation(ChooserMotion.words, value: chooser.middle)
        }
        .accessibilityHidden(true)
    }

    /// With the row as it scrolls.
    private struct Dots: View {
        let position: CGFloat
        let palette: Palette

        var body: some View {
            HStack(spacing: 9) {
                ForEach(0..<CardRow.count, id: \.self) { index in
                    let near = max(0, 1 - abs(Double(CGFloat(index) - position)))
                    Circle().fill(palette.muted.opacity(0.5)).overlay { Circle().fill(palette.ink).opacity(near) }
                        .frame(width: 7, height: 7).scaleEffect(1 + near / 7)
                }
            }
        }
    }
}

/// "Use this layout", or on the one in use that it is.
private struct UseButton: View {
    let chooser: LayoutChooser
    let palette: Palette
    let use: () -> Void

    var body: some View {
        let changes = chooser.changes
        ZStack {
            Button(action: use) {
                Text("Use this layout").foregroundStyle(palette.background).modifier(Size())
                    .background { Capsule().fill(palette.ink) }
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .opacity(changes ? 1 : 0).allowsHitTesting(changes).accessibilityHidden(!changes)
            .accessibilityIdentifier("useLayout")
            Label { Text("In use") } icon: { Image(systemName: "checkmark").font(AppFont.text(14, weight: .semibold)) }
                .foregroundStyle(palette.secondary).modifier(Size())
                .overlay { Capsule().strokeBorder(palette.chooserEdge) }
                .opacity(changes ? 0 : 1).accessibilityHidden(changes)
                .accessibilityElement(children: .combine)
        }
        .animation(ChooserMotion.words, value: changes)
    }

    private struct Size: ViewModifier {
        func body(content: Content) -> some View {
            content.font(AppFont.text(16, weight: .semibold)).multilineTextAlignment(.center)
                .padding(.horizontal, 24).padding(.vertical, 12).frame(minWidth: 198, minHeight: 50)
        }
    }
}

/// VoiceOver: the cards as one thing to adjust, with the middle one's name, its line and whether it is in use. A double tap
/// uses it.
private struct SpokenCards: ViewModifier {
    let chooser: LayoutChooser
    let turn: (DashboardLayout) -> Void
    let use: () -> Void

    func body(content: Content) -> some View {
        let layouts = DashboardLayout.allCases, middle = chooser.middle
        content
            .accessibilityElement()
            .accessibilityLabel(Text(verbatim: middle.name()))
            .accessibilityValue(Text(verbatim: ([middle.line()] + (chooser.changes ? [] : [String(localized: "In use")]))
                .joined(separator: ", ")))
            .accessibilityAdjustableAction { direction in
                let index = (layouts.firstIndex(of: middle) ?? 0) + (direction == .increment ? 1 : -1)
                if layouts.indices.contains(index) { turn(layouts[index]) }
            }
            .accessibilityAction(.default, use)
            .accessibilityIdentifier("layoutCards")
    }
}

// MARK: - the hold that opens it

/// A finger held still for half a second on an empty spot: anything that is neither a control nor the graph, which keep their
/// own touches. A finger that moves before that is the scroll's, the pages' or the refresh's, which begin by moving.
struct EmptySpotHold: UIGestureRecognizerRepresentable {
    static let duration = 0.5
    /// nil: a hold does nothing.
    let held: (() -> Void)?

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let hold = UILongPressGestureRecognizer()
        hold.minimumPressDuration = Self.duration
        hold.delegate = context.coordinator
        hold.isEnabled = held != nil
        return hold
    }

    func updateUIGestureRecognizer(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        recognizer.isEnabled = held != nil
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        if recognizer.state == .began { held?() }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        /// UIKit's own controls (the range picker, the menus' buttons).
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            sequence(first: touch.view, next: { $0?.superview }).allSatisfy { !($0 is UIControl) }
        }
    }
}
