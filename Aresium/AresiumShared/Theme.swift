import SwiftUI
import CoreText

struct Palette {
    /// Aresium's one accent, a steel blue (the owner, 2026-12-12): a placeholder until the app's icon picks its own colour,
    /// so it is set here alone. It marks what is chosen (switches, the picked tile) and the Accounts page's graph (a
    /// category's graph takes the category's colour, v3). Red and green stay for money out and in.
    private static let lightAccent = Color(hex: "345D92")
    private static let darkAccent = Color(hex: "8FAADD")
    /// For the shared pieces (Settings' switches, `EmpireSwitchStyle`). Settings' wall stays plain, as the app's (v3: no
    /// light at the top, the owner, 2026-12-12).
    static let appAccent = AppAccent(color: Color(light: lightAccent, dark: darkAccent), deep: lightAccent, lightsWall: false)

    let theme: AppTheme
    var dark: Bool { theme != .light }
    var red: Bool { theme == .red }
    var background: Color { Color(hex: red ? "34060F" : dark ? "050507" : "ECEDF2") }
    var ink: Color { Color(hex: red ? "FFF5F5" : dark ? "F6F7FB" : "0A0C12") }
    var secondary: Color { red ? Color(hex: "FFECEE").opacity(0.86) : Color(hex: dark ? "B3B9C6" : "525A69") }
    /// The dark one a step lighter than the website's 6B7280 since v3, as the cards it stands on are lighter (4.7 to 1 on
    /// a card).
    var muted: Color { red ? Color(hex: "FFD6DA").opacity(0.6) : Color(hex: dark ? "7A8291" : "88919F") }
    var line: Color { red ? Color(hex: "FFD2D8").opacity(0.16) : (dark ? Color.white : Color(hex: "0F1428")).opacity(dark ? 0.08 : 0.10) }
    var grid: Color { red ? Color(hex: "FFD2D8").opacity(0.10) : (dark ? Color.white : Color(hex: "0F1428")).opacity(dark ? 0.05 : 0.07) }
    /// The guide line under a finger reading a graph (the website's `--guide`, brief 56).
    var guide: Color { red ? Color(hex: "FFDCE1").opacity(0.45) : (dark ? Color.white : Color(hex: "0F1428")).opacity(dark ? 0.22 : 0.28) }
    /// The cards. In dark mode (v3, the owner found it too monotone) solid steps above the near-black wall, as iOS lifts
    /// its grouped cells, so a card stands apart by its surface and not only by its thin edge.
    var card: Color { red ? Color(hex: "2C050F").opacity(0.52) : dark ? Color(hex: "13151A") : Color.white.opacity(0.74) }
    var card2: Color { red ? Color(hex: "400915").opacity(0.56) : dark ? Color(hex: "1B1D23") : Color(hex: "F7F8FB").opacity(0.82) }
    /// The two cards under the big number (brief 390): the card colour as it stands on the wall, without seeing through it,
    /// so a soft shadow under it shows only around it; in dark and red mode the card and its edge alone.
    var raisedCard: Color { red ? card : dark ? Color(hex: "16181D") : Color(hex: "FAFBFD") }
    /// The light on their upper part, fading downwards, and their edge: bright at the top left, quiet at the bottom right
    /// (brief 401, the glass of `GlassCard`). On the light wall the card is lit already.
    var raisedSheen: Color { red ? Color(hex: "FFD2D8").opacity(0.07) : dark ? Color.white.opacity(0.045) : .clear }
    var raisedEdge: Color { red ? Color(hex: "FFD2D8").opacity(0.30) : Color.white.opacity(dark ? 0.13 : 0.95) }
    var raisedEdgeShade: Color { red ? Color(hex: "FFD2D8").opacity(0.09) : Color.white.opacity(dark ? 0.05 : 0.7) }
    var cardShadow: Color { dark ? .clear : Color(hex: "0F1628").opacity(0.16) }
    /// The month picked in its list: a card under its row with the line around it.
    var pickedRow: Color { red ? card2 : dark ? Color(hex: "1B1D23") : card }
    var pickedEdge: Color { dark && !red ? Color.white.opacity(0.14) : line }
    /// The chooser of the layouts (brief 390): what its cards lie on, a step away from the wall they show, their edge and
    /// shadow, and Cancel's surface.
    var chooserBackdrop: Color { Color(hex: red ? "1C0309" : dark ? "17181E" : "D9DCE4") }
    var chooserEdge: Color { red ? Color(hex: "FFD2D8").opacity(0.24) : dark ? Color.white.opacity(0.16) : Color(hex: "0F1428").opacity(0.20) }
    var chooserShadow: Color { dark ? Color.black.opacity(0.5) : Color(hex: "0F1628").opacity(0.26) }
    var chooserButton: Color { red ? Color(hex: "43101C") : Color(hex: dark ? "26282F" : "F7F8FB") }
    /// The expense series in charts. On the red wall the light ink, as the widget's line and the expense text: the
    /// website's black (0A0A0A) all but vanished on the app's darker red wall (about 1.3:1, brief 46).
    var expense: Color { red ? ink : Color(hex: dark ? "FF2D4B" : "E11030") }
    /// Text in the expense colour (headings, amounts, errors): in red mode the light ink, since black text on the red
    /// wall cannot be read (about 1.3:1). In light and dark a red that reads as text (v3): "Expenses" in its colour is 12.5
    /// to 14 pt and also stands on its sum's light (`expenseLight`), where the graph's reds read at 4.2 to 1 (light mode on
    /// the wall) and 4.3 (dark mode on its light); these read at 4.7 and 5 there.
    var expenseText: Color { red ? ink : Color(hex: dark ? "FF5269" : "BA0D27") }
    var income: Color { Color(hex: "34E27A") }
    /// Text in the income colour (headings, amounts): the bright green can't be read on the light wall (1.4 to 1), so there
    /// it is a dark one (brief 387; v3 a little deeper than Settings' #12784A, so "Income" reads at 4.5 to 1 also on its
    /// sum's light). Graph lines and bars keep the bright one.
    var incomeText: Color { dark ? income : Color(hex: "0F7046") }
    /// "Income" and "Expenses" over their sums (Numbers' cards, the three numbers; the owner's idea, 2026-12-12): each in
    /// its side's colour, so the same word has the same colour on every screen. Red mode keeps its own look: its second
    /// ink for both.
    func sideName(income: Bool) -> Color { red ? secondary : income ? incomeText : expenseText }
    /// Numbers' bar of a month that kept money (v3: a little colour where it carries meaning, the sums stay ink): the
    /// category set's green, calmer than the income's bright one on the dark wall, where eight bars of it glared; red
    /// mode's ink.
    var gainBar: Color { red ? ink : CategoryHue.green.color(dark: dark) }

    // Categories (the calmer look v3, the owner, 2026-12-12): a category's colour shows only on its symbol, inside a small
    // square tinted faintly with the same colour, and on its page's graph; tiles, rows, chips and bars stay neutral. The
    // colour comes from the data (`Category.color`, the engine's or an own category's), drawn in the harmonised set
    // (`CategoryHue`). Red mode keeps its own look: the symbols in its quiet ink.
    /// A category's symbol: on its row's square, a category page's header, the change window's tiles, the widget.
    func categoryMark(_ stored: String?) -> Color {
        red ? secondary : CategoryHue.of(stored).color(dark: dark)
    }
    /// The small square under a category's symbol: its colour, faint (red mode: the quiet well).
    func categorySquare(_ stored: String?) -> Color {
        red ? categoryWell : CategoryHue.of(stored).color(dark: dark).opacity(dark ? 0.17 : 0.12)
    }
    /// A category's graph line (its page; a name's page whose payments are all in one category); red mode's ink.
    func categoryLine(_ stored: String?) -> Color { red ? ink : categoryMark(stored) }
    /// The fill of the change window's tiles and of a category's chip: neutral.
    var categoryTile: Color { card2 }
    /// A category's share of the list's largest, the bar under its name: one quiet ink for all, so its length and the
    /// amount beside it say how much.
    var categoryBar: Color { secondary }
    /// Red mode's square under a category's symbol, where categories have no colour (a well, as in iOS Settings); the
    /// action tiles (New category, Other category…) have none.
    var categoryWell: Color {
        red ? Color(hex: "FFD2D8").opacity(0.13) : (dark ? Color.white : Color(hex: "0F1428")).opacity(dark ? 0.09 : 0.065)
    }

    /// The dashed edge of the change window's action tiles (New category, Other category…), which have no fill.
    var actionTileEdge: Color {
        red ? Color(hex: "FFD2D8").opacity(0.34) : (dark ? Color.white : Color(hex: "0F1428")).opacity(dark ? 0.24 : 0.26)
    }

    /// The accent (`Palette.appAccent`); in red mode its light ink, as the red wall's other marks.
    var accent: Color { red ? ink : dark ? Self.darkAccent : Self.lightAccent }
    /// The change window's choice while it is picked: a tint of the accent over the tile (`categoryTile`), with an accent
    /// edge and tick. Over the tile, not the wall, so the category's symbol keeps 3 to 1 on its square there.
    var pickedTile: Color { accent.opacity(red ? 0.16 : dark ? 0.16 : 0.08) }

    /// The soft light behind the sum of the side shown under Income and Expenses (`ThreeNumbers`), in that side's colour:
    /// faint on the light wall, more visible on the dark. Drawn as a gradient, never as a shadow or a blur.
    var incomeLight: Color { income.opacity(dark ? 0.24 : 0.20) }
    var expenseLight: Color { expense.opacity(red ? 0.16 : dark ? 0.26 : 0.11) }

    func wordGradient(width: CGFloat, height: CGFloat) -> LinearGradient {
        let stops: [Gradient.Stop] = red ? [
            .init(color: .white.opacity(0.5), location: 0),
            .init(color: .white.opacity(0.16), location: 0.6),
            .init(color: .white.opacity(0.05), location: 1)
        ] : [
            .init(color: Color(hex: dark ? "F6F7FB" : "0A0C12"), location: 0),
            .init(color: Color(hex: "7F7F7F").opacity(0.18), location: 1)
        ]
        // The mobile gradient's final stop is at 116%, beyond the glyph bounds.
        return LinearGradient(cssAngle: 177, stops: stops, size: CGSize(width: width, height: height),
                              endFraction: red ? 1 : 1.16)
    }
}

private extension LinearGradient {
    init(cssAngle: Double, stops: [Gradient.Stop], size: CGSize, endFraction: Double = 1) {
        let angle = cssAngle * .pi / 180
        let dx = sin(angle)
        let dy = -cos(angle)
        let length = abs(size.width * dx) + abs(size.height * dy)
        let halfX = dx * length / (2 * max(1, size.width))
        let halfY = dy * length / (2 * max(1, size.height))
        let start = UnitPoint(x: 0.5 - halfX, y: 0.5 - halfY)
        self.init(stops: stops, startPoint: start,
                  endPoint: UnitPoint(x: start.x + 2 * halfX * endFraction,
                                      y: start.y + 2 * halfY * endFraction))
    }
}

private struct WallLinear: View {
    let angle: Double
    let stops: [Gradient.Stop]
    var body: some View {
        GeometryReader { geometry in
            LinearGradient(cssAngle: angle, stops: stops, size: geometry.size)
        }
    }
}

extension CategoryHue {
    /// The hue's tone in that mode.
    func color(dark: Bool) -> Color { Color(hex: dark ? self.dark : light) }
    /// Both tones, following the window's look: for the screens drawn in the shared ink (Settings' category list).
    var color: Color { Color(light: Color(hex: light), dark: Color(hex: dark)) }
}

extension Color {
    init(hex: String) {
        let value = UInt64(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0x9AA6B8
        self.init(.sRGB, red: Double((value >> 16) & 255) / 255,
                  green: Double((value >> 8) & 255) / 255, blue: Double(value & 255) / 255, opacity: 1)
    }
}


/// CSS radial gradients use independent horizontal/vertical radii and may sit offscreen.
private struct WallGlow: View {
    let color: Color
    let center: UnitPoint
    let radius: CGSize
    let fade: Double

    var body: some View {
        Canvas { context, size in
            context.translateBy(x: size.width * center.x, y: size.height * center.y)
            context.scaleBy(x: size.width * radius.width, y: size.height * radius.height)
            let rect = CGRect(x: -10, y: -10, width: 20, height: 20)
            context.fill(Path(rect), with: .radialGradient(
                Gradient(stops: [.init(color: color, location: 0), .init(color: .clear, location: fade)]),
                center: .zero, startRadius: 0, endRadius: 1))
        }.allowsHitTesting(false)
    }
}

struct Wall: View {
    let palette: Palette
    var body: some View {
        ZStack {
            if palette.red {
                WallLinear(angle: 176, stops: [
                    .init(color: Color(hex: "520A1A"), location: 0),
                    .init(color: Color(hex: "320510"), location: 0.52),
                    .init(color: Color(hex: "140206"), location: 1)
                ])
                WallGlow(color: Color(hex: "140106").opacity(0.92), center: UnitPoint(x: 0.86, y: 1.22),
                         radius: CGSize(width: 0.72, height: 0.56), fade: 0.56)
                WallGlow(color: Color(hex: "9E142C").opacity(0.32), center: UnitPoint(x: 0.5, y: -0.16),
                         radius: CGSize(width: 0.62, height: 0.32), fade: 0.56)
                WallLinear(angle: 118, stops: [.init(color: .white.opacity(0.10), location: 0),
                                       .init(color: .white.opacity(0.02), location: 0.16),
                                       .init(color: .clear, location: 0.34)])
                WallGlow(color: Color(hex: "FF7887").opacity(0.15), center: UnitPoint(x: 0.5, y: 0.01),
                         radius: CGSize(width: 0.58, height: 0.26), fade: 0.60)
            } else {
                // A plain wall (v3, the owner, 2026-12-12: no light at the top, in light and dark; red mode keeps its own).
                palette.background
            }
        }.ignoresSafeArea()
    }
}
