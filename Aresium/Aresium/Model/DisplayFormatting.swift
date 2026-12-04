import Foundation

enum ChartAxis {
    /// The points with a label under the graph: every one up to 12, every fifth of a month's days, and always the last.
    /// Fewer where they would touch (brief 387, larger text): then every second, third and so on of those.
    /// `width`: from the first point to the last; `label`: how wide a label is drawn.
    static func ticks(_ points: [ChartPoint], width: CGFloat = .infinity, gap: CGFloat = 5,
                      label: (String) -> CGFloat = { _ in 0 }) -> [Int] {
        let last = points.count - 1
        guard last > 0 else { return points.map(\.index) }
        let step = points.count <= 12 ? 1 : 5
        for every in stride(from: step, through: last, by: step) {
            var offsets = Array(stride(from: 0, to: last, by: every))
            func touch(_ a: Int, _ b: Int) -> Bool {
                let room = width * CGFloat(b - a) / CGFloat(last)
                return room < (label(points[a].label) + label(points[b].label)) / 2 + gap
            }
            // The last point's label stays; the one before it goes if it is too near, as 26 beside 30.
            if offsets.count > 1, let before = offsets.last, touch(before, last) { offsets.removeLast() }
            offsets.append(last)
            if !zip(offsets, offsets.dropFirst()).contains(where: touch) { return offsets.map { points[$0].index } }
        }
        return [points[last].index]
    }

    /// The x range for a chart of one point (one month of data, or the first day): a line needs two points, so that one
    /// is drawn as a stem with a dot in the middle of the plot (`SeriesChart`). nil with more points or none: the
    /// chart's own range.
    static func singlePointDomain(_ points: [ChartPoint]) -> ClosedRange<Int>? {
        guard points.count == 1, let index = points.first?.index else { return nil }
        return (index - 1)...(index + 1)
    }
}
