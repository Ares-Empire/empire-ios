import SwiftUI

/// A small line in capitals: a page's months, a list's heading, the year a list goes on in.
struct CapsLabel: View {
    let text: String
    let color: Color

    var body: some View {
        Text(verbatim: text.uppercased()).font(AppFont.text(11, weight: .semibold)).tracking(1.3).foregroundStyle(color)
            .accessibilityLabel(Text(verbatim: text))
    }
}

/// The same capitals as a way somewhere, a little stronger than the line they stand on, with a chevron towards it
/// ("OVERVIEW ›", "DECEMBER SO FAR ›", "‹ OCTOBER", "NOV 2026 ⌄" for a menu).
struct CapsLink: View {
    let text: String
    /// Where the chevron points: to a page or a later month, to an earlier one, or down to a menu.
    var chevron = Edge.trailing
    let palette: Palette

    var body: some View {
        HStack(spacing: 4) {
            if chevron == .leading { symbol("chevron.left") }
            CapsLabel(text: text, color: palette.secondary).multilineTextAlignment(.leading)
            if chevron == .trailing { symbol("chevron.right") }
            if chevron == .bottom { symbol("chevron.down") }
        }
        .foregroundStyle(palette.secondary)
        .minimumTapArea()
    }

    /// Laid over an empty piece of its size: a symbol has a baseline of its own, which lifted or sank the words beside the
    /// range line at the larger text sizes (brief 387).
    private func symbol(_ name: String) -> some View {
        Color.clear.frame(width: chevron == .bottom ? 10 : 7, height: 10)
            .overlay { Image(systemName: name).font(.system(size: 9, weight: .bold)) }
            .accessibilityHidden(true)
    }
}

/// A page's months, and on Current its other month, one tap away (brief 215: the running month while the first days
/// show the month before, and back); below each other where a larger text size leaves no room for both.
struct RangeLine: View {
    let store: DashboardStore
    let palette: Palette
    let scope: DashboardScope
    /// Current's month is a menu of all months (brief 390): where no graph leads to them.
    var picksMonth = false

    var body: some View {
        if scope.isCurrent, let other = store.otherMonth(scope), let shown = store.month(scope) {
            let link = OtherMonthLink(month: other, later: other.key > shown.key, palette: palette) {
                store.showCurrent(month: other.key)
            }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    range.lineLimit(1)
                    Spacer(minLength: 8)
                    link.lineLimit(1)
                }
                VStack(alignment: .leading, spacing: 6) {
                    range
                    link
                }
            }
        } else {
            range
        }
    }

    @ViewBuilder private var range: some View {
        if picksMonth, scope.isCurrent, let months = store.dashboard?.selectableMonths, months.count > 1,
           let shown = store.month(scope) {
            MonthMenu(months: months, shown: shown, palette: palette) { store.showCurrent(month: $0) }
        } else {
            CapsLabel(text: store.rangeLabel(scope), color: palette.muted)
        }
    }
}

/// The month shown as a menu of all of them, newest first, the one shown ticked (brief 390).
private struct MonthMenu: View {
    let months: [Month]
    let shown: Month
    let palette: Palette
    let show: (String) -> Void

    var body: some View {
        Menu {
            Picker(selection: Binding(get: { shown.key }, set: { show($0) })) {
                ForEach(months.reversed()) { Text(verbatim: ResultWording.month($0)).tag($0.key) }
            } label: { EmptyView() }
            .pickerStyle(.inline)
        } label: {
            CapsLink(text: shown.isLeftOut ? CurrentMonthWording.other(shown) : shown.title(),
                     chevron: .bottom, palette: palette)
        }
        .menuOrder(.fixed)
        .accessibilityLabel(Text("Month"))
        .accessibilityValue(Text(verbatim: ResultWording.month(shown)))
        .accessibilityIdentifier("monthMenu")
    }
}

/// The range line's way to Current's other month (brief 215): its name in the line's own small capitals
/// ("NOVEMBER SO FAR ›", "‹ OCTOBER"). A tap shows that month until the app goes to the background.
private struct OtherMonthLink: View {
    let month: Month
    /// The month comes after the one shown (the chevron points forward).
    let later: Bool
    let palette: Palette
    let show: () -> Void

    var body: some View {
        let words = CurrentMonthWording.other(month)
        Button(action: show) { CapsLink(text: words, chevron: later ? .trailing : .leading, palette: palette) }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: words))
            .accessibilityIdentifier("otherMonth")
    }
}
