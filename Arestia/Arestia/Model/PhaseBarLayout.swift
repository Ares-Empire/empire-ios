import CoreGraphics

/// Where the Motion screen's 24-hour bar draws its pieces and where each piece answers a tap, in points from the bar's
/// leading edge. Pure, so tests pin it.
enum PhaseBarLayout {
    /// The track's padding around the pieces, at the bar's ends as above and below them.
    static let inset: CGFloat = 4
    /// Half the space between two pieces that meet.
    static let gap: CGFloat = 1.5
    /// A piece of a few minutes is still drawn this wide.
    static let minimumVisible: CGFloat = 3
    /// The tap area a piece gets where there is room (CLAUDE.md → The look).
    static let minimumHit: CGFloat = 44

    struct Span: Equatable {
        var lower: CGFloat
        var upper: CGFloat

        var width: CGFloat { upper - lower }
        var center: CGFloat { (lower + upper) / 2 }
    }

    /// A piece's drawn span for minutes `start`…`end` of the day on a bar `width` wide: inset at the bar's ends, a little
    /// apart from its neighbours, and at least `minimumVisible` wide around its middle.
    static func visible(start: Int, end: Int, width: CGFloat) -> Span {
        let lower = width * CGFloat(start) / 1440 + (start == 0 ? inset : gap)
        let upper = width * CGFloat(end) / 1440 - (end == 1440 ? inset : gap)
        guard upper - lower < minimumVisible else { return Span(lower: lower, upper: upper) }
        let middle = (lower + upper) / 2
        return Span(lower: middle - minimumVisible / 2, upper: middle + minimumVisible / 2)
    }

    /// The drawn spans of pieces given in the order of the day (`(start, end)` minutes): `visible` for each, then kept
    /// inside the bar and apart from each other. Pieces of a minute or two, widened to `minimumVisible`, could otherwise
    /// reach into a neighbour (22:00–00:01 before 00:01–00:02), and a tap there would open the neighbour. Where two
    /// meet, the overlap is split at its middle.
    static func drawn(_ pieces: [(start: Int, end: Int)], width: CGFloat) -> [Span] {
        var spans = pieces.map { visible(start: $0.start, end: $0.end, width: width) }
        for index in spans.indices {
            spans[index].lower = max(spans[index].lower, 0)
            spans[index].upper = min(spans[index].upper, width)
        }
        for index in spans.indices.dropFirst() where spans[index - 1].upper > spans[index].lower {
            let middle = (spans[index - 1].upper + spans[index].lower) / 2
            spans[index - 1].upper = max(spans[index - 1].lower, middle)
            spans[index].lower = min(spans[index].upper, max(middle, spans[index - 1].upper))
        }
        return spans
    }

    /// Each piece's tap area, for drawn spans in the order of the day: the span itself, widened to `minimumHit` around
    /// its middle only into free space. Between two pieces the free space is split at its midpoint, so a tap never
    /// opens a neighbour, and nothing reaches past the bar's ends. A piece whose share stays under `minimumHit` (short
    /// phases side by side) keeps the smaller area; its full-size row under the bar opens it too.
    static func hitSpans(_ spans: [Span], width: CGFloat) -> [Span] {
        spans.indices.map { index in
            let span = spans[index]
            let half = max(span.width, minimumHit) / 2
            let floor = index == spans.startIndex ? 0 : (spans[index - 1].upper + span.lower) / 2
            let ceiling = index == spans.index(before: spans.endIndex) ? width : (span.upper + spans[index + 1].lower) / 2
            let lower = max(span.center - half, floor)
            // Overlapping spans (a schedule flatd would refuse, shown while a mode change is asked) leave no room.
            return Span(lower: lower, upper: max(lower, min(span.center + half, ceiling)))
        }
    }
}
