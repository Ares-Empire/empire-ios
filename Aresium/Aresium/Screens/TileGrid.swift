import SwiftUI
import UIKit

// The change window's and the sorting's tiles side by side (brief 387): two a row, every row as high as its higher tile,
// and one a row where a larger text size would break a name inside a word.

/// Two tiles a row, or one while half the width is less than `minimum`.
struct TileGrid: Layout {
    /// What a tile needs so its longest word stays whole; nil: two a row whatever the names.
    let minimum: CGFloat?
    var columnSpacing: CGFloat = 8
    var rowSpacing: CGFloat = 9

    static func columns(width: CGFloat, spacing: CGFloat, minimum: CGFloat?) -> Int {
        guard let minimum else { return 2 }
        return (width - spacing) / 2 >= minimum ? 2 : 1
    }

    private struct Row {
        let tiles: Range<Int>
        let height: CGFloat
    }

    private func rows(width: CGFloat, _ subviews: Subviews) -> (tile: CGFloat, rows: [Row]) {
        let columns = Self.columns(width: width, spacing: columnSpacing, minimum: minimum)
        let tile = (width - columnSpacing * CGFloat(columns - 1)) / CGFloat(columns)
        let rows = stride(from: 0, to: subviews.count, by: columns).map { start in
            let tiles = start..<min(start + columns, subviews.count)
            return Row(tiles: tiles, height: tiles.map {
                subviews[$0].sizeThatFits(ProposedViewSize(width: tile, height: nil)).height
            }.max() ?? 0)
        }
        return (tile, rows)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions(by: CGSize(width: 320, height: 0)).width
        guard width.isFinite, width > 0 else { return .zero }
        let rows = rows(width: width, subviews).rows
        return CGSize(width: width, height: rows.map(\.height).reduce(0, +) + rowSpacing * CGFloat(max(0, rows.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (tile, rows) = rows(width: bounds.width, subviews)
        var y = bounds.minY
        for row in rows {
            for (column, index) in row.tiles.enumerated() {
                subviews[index].place(at: CGPoint(x: bounds.minX + CGFloat(column) * (tile + columnSpacing), y: y),
                                      proposal: ProposedViewSize(width: tile, height: row.height))
            }
            y += row.height + rowSpacing
        }
    }
}

/// How wide the app's text draws its longest word, so a layout can give it the room: a text in too narrow a frame breaks
/// inside the word.
enum LongestWord {
    static func width(in texts: [String], size: CGFloat, weight: UIFont.Weight = .semibold, at typeSize: DynamicTypeSize) -> CGFloat {
        line(texts.flatMap { $0.split(whereSeparator: \.isWhitespace).map(String.init) }, size: size, weight: weight, at: typeSize)
    }

    /// The longest text as one line, for columns that stand below each other in every row; `name`: one of `AppFont`'s.
    static func line(_ texts: [String], name: String = AppFont.textName, size: CGFloat, weight: UIFont.Weight = .semibold,
                     at typeSize: DynamicTypeSize) -> CGFloat {
        let descriptor = UIFontDescriptor(name: name, size: size)
            .addingAttributes([.traits: [UIFontDescriptor.TraitKey.weight: weight]])
        return measure(texts, descriptor, size: size, at: typeSize)
    }

    /// The longest of a column of amounts as `AppFont.amount` sets them (even-width figures).
    static func amounts(_ texts: [String], size: CGFloat, weight: UIFont.Weight = .semibold,
                        at typeSize: DynamicTypeSize) -> CGFloat {
        measure(texts, AppFont.amountDescriptor(size: size, weight: weight), size: size, at: typeSize)
    }

    private static func measure(_ texts: [String], _ descriptor: UIFontDescriptor, size: CGFloat,
                                at typeSize: DynamicTypeSize) -> CGFloat {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(typeSize))
        let font = UIFontMetrics(forTextStyle: .body).scaledFont(for: UIFont(descriptor: descriptor, size: size),
                                                                 compatibleWith: traits)
        return Set(texts).map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max().map { ceil($0) } ?? 0
    }
}
