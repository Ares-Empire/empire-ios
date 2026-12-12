import Foundation

/// The categories' colours on screen (the calmer look v3, the owner, 2026-12-12): one harmonised set of hues, each a
/// light/dark pair of about the same lightness and strength, a little toned down, so no category shouts and the dark mode
/// gets colour without neon. A category's colour stays in the data as the engine or the own-category picker chose it
/// (`Category.color`, the export); the screens draw it in the set's hue nearest to it (`of(_:)`), greys as slate. Only a
/// category's symbol and the square under it, and its page's graph, take the colour (`Palette.categoryMark(_:)`).
nonisolated enum CategoryHue: String, CaseIterable, Sendable {
    case rose, red, orange, amber, yellow, lime, green, teal, cyan, blue, indigo, violet, magenta, slate

    /// Where the hue stands on the OKLCH colour wheel, in degrees (slate has none).
    var angle: Double? {
        switch self {
        case .rose: 8
        case .red: 27
        case .orange: 50
        case .amber: 72
        case .yellow: 95
        case .lime: 128
        case .green: 152
        case .teal: 180
        case .cyan: 222
        case .blue: 256
        case .indigo: 281
        case .violet: 306
        case .magenta: 345
        case .slate: nil
        }
    }

    /// The light mode's tone (#RRGGBB): each at about 3.7 to 1 on the light wall, so the symbol reads at 3 to 1 on its
    /// tinted square (WCAG's graphics).
    var light: String {
        switch self {
        case .rose: "C7526E"
        case .red: "C9554B"
        case .orange: "BD5F20"
        case .amber: "A86D05"
        case .yellow: "8F7801"
        case .lime: "5F8616"
        case .green: "288A4D"
        case .teal: "0D8978"
        case .cyan: "1784A2"
        case .blue: "367AD0"
        case .indigo: "6E6DD8"
        case .violet: "9761C9"
        case .magenta: "BF5295"
        case .slate: "707A88"
        }
    }

    /// The dark mode's tone (#RRGGBB): each at about 7.8 to 1 on the dark wall, a little stronger than the light ones, as
    /// colour on near-black looks paler.
    var dark: String {
        switch self {
        case .rose: "F07C94"
        case .red: "F37E73"
        case .orange: "E68951"
        case .amber: "D49338"
        case .yellow: "B89E35"
        case .lime: "83AD46"
        case .green: "4CB36F"
        case .teal: "1FB49E"
        case .cyan: "33ADD1"
        case .blue: "66A3F3"
        case .indigo: "9497F8"
        case .violet: "BC8BED"
        case .magenta: "E57FBB"
        case .slate: "96A2B0"
        }
    }

    /// Below this OKLCH chroma a stored colour counts as grey: the greys and grey-blues of Not sorted, Other, Own
    /// transfers, Fees, Work and Electronics reach 0.063, the faintest real colour (Pets) 0.123.
    static let greyChroma = 0.09

    /// The hue a stored colour (`#RRGGBB`) is drawn in: the nearest on the wheel, slate for greys, for none (nil) and for
    /// anything that isn't such a colour.
    static func of(_ stored: String?) -> CategoryHue {
        guard let stored, let (chroma, angle) = oklch(stored), chroma >= greyChroma else { return .slate }
        func distance(_ hue: CategoryHue) -> Double {
            guard let centre = hue.angle else { return .infinity }
            let apart = abs(centre - angle).truncatingRemainder(dividingBy: 360)
            return min(apart, 360 - apart)
        }
        return allCases.min { distance($0) < distance($1) } ?? .slate
    }

    /// A `#RRGGBB` colour's chroma and hue angle in OKLCH (Björn Ottosson's Oklab, from sRGB); nil if it is no such colour.
    static func oklch(_ stored: String) -> (chroma: Double, angle: Double)? {
        let digits = stored.hasPrefix("#") ? String(stored.dropFirst()) : stored
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        func linear(_ shift: UInt32) -> Double {
            let part = Double((value >> shift) & 0xFF) / 255
            return part <= 0.04045 ? part / 12.92 : pow((part + 0.055) / 1.055, 2.4)
        }
        let (r, g, b) = (linear(16), linear(8), linear(0))
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        let a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
        let bb = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        let angle = atan2(bb, a) * 180 / .pi
        return (hypot(a, bb), angle < 0 ? angle + 360 : angle)
    }
}
