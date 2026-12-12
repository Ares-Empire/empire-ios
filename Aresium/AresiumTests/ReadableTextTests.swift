import SwiftUI
import Testing
import UIKit
@testable import Aresium

/// Brief 387, part 6: what the light mode writes in ink, the dark green and the second ink reads at 4.5 to 1 at least, on
/// the wall and the cards; dark and red mode keep their colours. Computed from the palette. The calmer look v3: a plain
/// wall; a category's colour (`CategoryHue`) only on its symbol, inside a square tinted with it, and on its page's graph,
/// its name ink on the neutral tile; the picked tile and the Accounts graph take the accent.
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

    /// Where a text can stand: the plain wall (v3: no light at the top any more) and the cards on it.
    private func walls(_ palette: Palette) -> [(String, [Color])] {
        [("the wall", [palette.background]),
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
        check("Expenses' name and amounts in its colour", light.expense, light.expenseText, walls(light))
        check("Overview's average line", light.muted, light.secondary, Array(walls(light).prefix(1)))
        check("the month's result", light.secondary, light.secondary, Array(walls(light).prefix(1)))
        check("Not counted's amounts", light.secondary, light.secondary, Array(walls(light).prefix(1)))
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

    /// The calmer look v3: every hue of the category set, as a symbol, reads at 3 to 1 (WCAG's graphics) on the square
    /// tinted with it, where that square stands on the wall (a list's row) and on the change window's tile, and as its page's
    /// graph line on the wall; in every mode (red mode: its quiet ink). A category's name (ink) reads at 4.5 to 1 on its
    /// tile; picked, the name stays ink on the accent's tint, and the accent's edge and tick reach 3 to 1 there.
    @Test func categoryColoursRead() {
        for theme in AppTheme.allCases {
            let palette = Palette(theme: theme)
            let tile = [palette.background, palette.categoryTile], picked = tile + [palette.pickedTile]
            for hue in CategoryHue.allCases {
                let stored = "#" + hue.light, mark = palette.categoryMark(stored), square = palette.categorySquare(stored)
                for (place, layers) in [("a row", [palette.background, square]), ("a tile", tile + [square]),
                                        ("a picked tile", picked + [square])] {
                    let seen = contrast(mark, on: layers)
                    #expect(seen >= 3, "\(theme) \(hue) symbol on its square on \(place): \(seen)")
                }
                let line = contrast(palette.categoryLine(stored), on: [palette.background])
                #expect(line >= 3, "\(theme) \(hue) graph line: \(line)")
            }
            #expect(contrast(palette.ink, on: tile) >= 4.5, "\(theme) name on its tile")
            #expect(contrast(palette.ink, on: picked) >= 4.5, "\(theme) picked name")
            #expect(contrast(palette.accent, on: picked) >= 3, "\(theme) picked edge and tick")
            // New category and Other category…: their dashed edge is seen against the sheet, and their words read.
            #expect(contrast(palette.actionTileEdge, on: [palette.background]) >= 1.5, "\(theme) action tile edge")
            #expect(contrast(palette.secondary, on: [palette.background]) >= 4.5, "\(theme) action tile words")
            let bar = contrast(palette.categoryBar, on: [palette.background, palette.grid])
            #expect(bar >= 3, "\(theme) bar: \(bar)")
        }
        // Red mode keeps its own look: no category colours there.
        let red = Palette(theme: .red)
        #expect(parts(red.categoryMark("#26E07A")) == parts(red.secondary))
    }

    /// The set is one set: in each mode its tones stand at about the same contrast to the wall (similar lightness), the
    /// light ones within 3.4 to 4.1 to 1, the dark ones within 7 to 8.6 to 1; and no two hues share a tone.
    @Test func theCategoryHuesAreHarmonised() {
        for (theme, range) in [(AppTheme.light, 3.4...4.1), (.dark, 7.0...8.6)] {
            let palette = Palette(theme: theme)
            for hue in CategoryHue.allCases {
                let seen = contrast(palette.categoryMark("#" + hue.light), on: [palette.background])
                #expect(range.contains(seen), "\(theme) \(hue): \(seen)")
            }
        }
        #expect(Set(CategoryHue.allCases.map(\.light)).count == CategoryHue.allCases.count)
        #expect(Set(CategoryHue.allCases.map(\.dark)).count == CategoryHue.allCases.count)
    }

    /// The accent (the owner, 2026-12-12): the Accounts graph and the switches' track reach 3 to 1 on the wall in light and
    /// dark (red mode draws them in its ink); the sums under Income and Expenses stay ink at 4.5 to 1 over the soft light
    /// behind the one shown, and "Income" and "Expenses" in their colours (v3) read beside them and on Numbers' cards.
    @Test func theAccentAndTheSumsLightRead() {
        for theme in AppTheme.allCases {
            let palette = Palette(theme: theme)
            let wall = [palette.background]
            #expect(contrast(palette.accent, on: wall) >= 3, "\(theme) accent on the wall")
            for (side, light, name) in [("income", palette.incomeLight, palette.sideName(income: true)),
                                        ("expenses", palette.expenseLight, palette.sideName(income: false))] {
                let sum = contrast(palette.ink, on: wall + [light])
                #expect(sum >= 4.5, "\(theme) \(side) sum on its light: \(sum)")
                for (place, layers) in [("the wall", wall), ("its light", wall + [light]),
                                        ("its card", [palette.background, palette.raisedCard])] {
                    let seen = contrast(name, on: layers)
                    #expect(seen >= 4.5, "\(theme) \(side)'s name on \(place): \(seen)")
                }
            }
            #expect(contrast(palette.secondary, on: wall) >= 4.5, "\(theme) the result's name")
            // Numbers' bar of a month that kept money: seen at 3 to 1.
            #expect(contrast(palette.gainBar, on: wall) >= 3, "\(theme) gain bar")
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
