import SwiftUI
import Testing
import UIKit
@testable import Aresium

/// Brief 387, part 6: what the light mode writes in ink, the dark green and the second ink reads at 4.5 to 1 at least, on
/// the wall and the cards; dark and red mode keep their colours. Computed from the palette. Since the calmer look no
/// category has a colour on screen: its name is ink and its symbol the second ink on the quiet tile (in its well on the
/// change window's tiles), in every mode; the wall's light, the picked tile and the one-line graphs take the accent.
struct ReadableTextTests {
    private typealias RGB = (r: Double, g: Double, b: Double)

    private func parts(_ color: Color) -> (rgb: RGB, alpha: Double) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        return ((Double(r), Double(g), Double(b)), Double(a))
    }

    /// The layers as drawn, the lowest (opaque) first.
    private func drawn(_ layers: [Color]) -> RGB {
        layers.reduce((0, 0, 0)) { under, layer in
            let (over, alpha) = parts(layer)
            return (under.r + (over.r - under.r) * alpha, under.g + (over.g - under.g) * alpha, under.b + (over.b - under.b) * alpha)
        }
    }

    /// WCAG 2's relative luminance and contrast.
    private func luminance(_ color: RGB) -> Double {
        func linear(_ part: Double) -> Double { part <= 0.04045 ? part / 12.92 : pow((part + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(color.r) + 0.7152 * linear(color.g) + 0.0722 * linear(color.b)
    }

    private func contrast(_ text: Color, on layers: [Color]) -> Double {
        let lights = [luminance(drawn(layers + [text])), luminance(drawn(layers))].sorted()
        return (lights[1] + 0.05) / (lights[0] + 0.05)
    }

    /// How much of the wall's two faint lights reaches a place (`Wall`: centre, radii, how far they reach), so that every
    /// place a text can stand is checked: from under the header, 0.15 of the height, to the foot.
    private func light(x: Double, y: Double) -> (top: Double, corner: Double) {
        func one(_ centre: (Double, Double), _ radius: (Double, Double), _ fade: Double) -> Double {
            let distance = hypot((x - centre.0) / radius.0, (y - centre.1) / radius.1)
            return max(0, 1 - distance / fade)
        }
        return (one((0.5, -0.12), (0.72, 0.52), 0.6), one((0.9, 1.2), (0.58, 0.5), 0.56))
    }

    /// The wall as it is drawn where its lights are strongest for text (the accent's light at the top and in the corner).
    private func walls(_ palette: Palette) -> [(String, [Color])] {
        let places = stride(from: 0.03, through: 0.97, by: 0.02).flatMap { x in stride(from: 0.15, through: 1, by: 0.01).map { (x, $0) } }
        let reach = places.map { light(x: $0.0, y: $0.1) }
        let top = reach.map(\.top).max() ?? 0, corner = reach.map(\.corner).max() ?? 0
        return [("the wall", [palette.background]),
                ("the wall's light", [palette.background, palette.wallLight.opacity(top)]),
                ("the wall's corner light", [palette.background, palette.wallCornerLight.opacity(corner)]),
                ("a card", [palette.background, palette.card]),
                ("a second card", [palette.background, palette.card2])]
    }

    @Test func lightModesChangedTextsReadAtLeastFourAndAHalfToOne() async throws {
        let catalog = try await AresiumEngine.bundledForPhone().catalog()
        let colors = Set(catalog.defaults.map { catalog.look($0.id).color } + OwnCategoryLook.colors + [PhoneDashboard.uncategorised.color]).sorted()
        #expect(colors.count > 20)
        let light = Palette(theme: .light)
        var table: [String] = []
        func check(_ name: String, _ old: Color, _ new: Color, _ places: [(String, [Color])]) {
            let before = places.map { contrast(old, on: $0.1) }.min() ?? 0
            let least = places.map { (contrast(new, on: $0.1), $0.0) }.min { $0.0 < $1.0 } ?? (0, "")
            #expect(least.0 >= 4.5, "\(name) on \(least.1): \(least.0)")
            table.append(String(format: "CONTRAST %@: %.1f -> %.1f (lowest, on %@)", name, before, least.0, least.1))
        }
        check("income heading and amounts", light.income, light.incomeText, walls(light))
        check("Overview's average line", light.muted, light.secondary, Array(walls(light).prefix(2)))
        check("the month's result", light.secondary, light.secondary, Array(walls(light).prefix(2)))
        check("Not counted's amounts", light.secondary, light.secondary, Array(walls(light).prefix(2)))
        // A category's name: each colour's own text on its tint before, ink on the quiet tile now (the calmer look).
        for (name, tint, tile) in [("tile names", 0.08, light.categoryTile), ("picked tile's name", 0.17, light.pickedTile),
                                   ("chip names", 0.12, light.categoryTile)] {
            let before = colors.map { contrast(Color(hex: $0), on: [light.background, Color(hex: $0).opacity(tint)]) }
            let now = contrast(light.ink, on: [light.background, tile])
            #expect(now >= 4.5, "\(name): \(now)")
            table.append(String(format: "CONTRAST %@ (%d colours): %.1f to %.1f -> %.1f", name, colors.count,
                                before.min() ?? 0, before.max() ?? 0, now))
        }
        for line in table { print(line) }
    }

    /// The calmer look: a category's name (ink) reads at 4.5 to 1 and its symbol and bar (the second ink) at 3 to 1, as
    /// WCAG asks of graphics, on its tile, in its well and on the wall, in every mode. Picked, the name stays ink on the
    /// accent's tint, and the accent's edge, symbol and tick reach 3 to 1 there.
    @Test func categoriesReadWithoutColours() {
        for theme in AppTheme.allCases {
            let palette = Palette(theme: theme)
            let tile = [palette.background, palette.categoryTile]
            for (place, layers) in [("the tile", tile), ("its well", tile + [palette.categoryWell]),
                                    ("the wall", [palette.background])] {
                let name = contrast(palette.ink, on: layers), mark = contrast(palette.categoryMark, on: layers)
                #expect(name >= 4.5, "\(theme) name on \(place): \(name)")
                #expect(mark >= 3, "\(theme) symbol on \(place): \(mark)")
            }
            let picked = [palette.background, palette.pickedTile]
            #expect(contrast(palette.ink, on: picked) >= 4.5, "\(theme) picked name")
            #expect(contrast(palette.accent, on: picked) >= 3, "\(theme) picked edge and tick")
            #expect(contrast(palette.accent, on: picked + [palette.categoryWell]) >= 3, "\(theme) picked symbol")
            // New category and Other category…: their dashed edge is seen against the sheet, and their words read.
            #expect(contrast(palette.actionTileEdge, on: [palette.background]) >= 1.5, "\(theme) action tile edge")
            #expect(contrast(palette.secondary, on: [palette.background]) >= 4.5, "\(theme) action tile words")
            let bar = contrast(palette.categoryBar, on: [palette.background, palette.grid])
            #expect(bar >= 3, "\(theme) bar: \(bar)")
        }
    }

    /// The accent (the owner, 2026-12-12): the one-line graphs and the switches' track reach 3 to 1 on the wall in light and
    /// dark (red mode draws them in its ink); the sums under Income and Expenses stay ink at 4.5 to 1 over the soft light
    /// behind the one shown, and their names in the second ink beside it.
    @Test func theAccentAndTheSumsLightRead() {
        for theme in AppTheme.allCases {
            let palette = Palette(theme: theme)
            for (place, wall) in walls(palette).prefix(3) {
                #expect(contrast(palette.accent, on: wall) >= 3, "\(theme) accent on \(place)")
                for (side, light) in [("income", palette.incomeLight), ("expenses", palette.expenseLight)] {
                    let sum = contrast(palette.ink, on: wall + [light])
                    #expect(sum >= 4.5, "\(theme) \(side) sum on its light on \(place): \(sum)")
                }
                #expect(contrast(palette.secondary, on: wall) >= 4.5, "\(theme) side names on \(place)")
            }
        }
        #expect(parts(Palette(theme: .red).accent) == parts(Palette(theme: .red).ink))
    }

    @Test func darkAndRedKeepTheirColours() {
        for theme in [AppTheme.dark, .red] {
            let palette = Palette(theme: theme)
            #expect(parts(palette.incomeText) == parts(Color(hex: "34E27A")))
        }
        // The graph's line stays the bright green in every mode.
        for theme in [AppTheme.light, .dark, .red] { #expect(parts(Palette(theme: theme).income) == parts(Color(hex: "34E27A"))) }
    }

    private func parts(_ color: Color) -> [Double] {
        let (rgb, alpha): (RGB, Double) = parts(color)
        return [rgb.r, rgb.g, rgb.b, alpha].map { ($0 * 255).rounded() }
    }
}
