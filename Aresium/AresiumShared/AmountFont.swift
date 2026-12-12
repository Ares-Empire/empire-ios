import CoreText
import SwiftUI
import UIKit

/// Aresium's amounts (the calmer look v3, the owner, 2026-12-12; `ares-empire/docs/BRAND.md` → Design rethink: monospace
/// digits for amounts read as "a developer made this"): Space Grotesk, the app's own text face, with even-width figures
/// (OpenType `tnum`), so amounts line up in their columns and a counting number keeps its width, as consumer finance
/// apps set them. JetBrains Mono stays for what is shown as the bank wrote it (an IBAN, the bank's own row, a file's
/// columns). The other Empire apps keep `AppFont.number` until the crown language decides.
extension AppFont {
    static func amount(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        text(size, weight: weight).monospacedDigit()
    }

    /// The same face as a UIKit font, for measuring a column of amounts before they are laid out (`LongestWord`).
    static func amountDescriptor(size: CGFloat, weight: UIFont.Weight) -> UIFontDescriptor {
        UIFontDescriptor(name: textName, size: size).addingAttributes([
            .traits: [UIFontDescriptor.TraitKey.weight: weight],
            .featureSettings: [[UIFontDescriptor.FeatureKey.type: kNumberSpacingType,
                                UIFontDescriptor.FeatureKey.selector: kMonospacedNumbersSelector]]
        ])
    }
}
