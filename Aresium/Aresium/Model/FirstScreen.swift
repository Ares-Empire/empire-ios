import Foundation

// The first screen (brief 25 (owner, 2026-10-27)): while the store is empty, Aresium shows a clear empty state ("No
// data yet", Import data, Start tour) instead of the dashboard, and it comes back after the tour as long as there is no
// data, so the tour's made-up data is never seen outside the tour. `MainScreen` decides what shows. Import data opens
// the file picker at once (brief 27 (owner, 2026-10-27): the file first); the category picker follows an import that
// added payments while none is chosen (`ImportStore.asksForCategories`). The look is `PhoneFirstScreen`
// (Screens/PhoneScreens.swift).

/// What the app shows in place of its dashboard (ContentView).
nonisolated enum MainScreen: Equatable, Sendable {
    /// The phone's store is opening, or did not open (`StoreStatusScreen`).
    case opening
    /// The tour on its made-up store (`TourScreen`).
    case tour
    /// Empty store: "No data yet" (`PhoneFirstScreen`).
    case firstScreen
    /// The dashboard: the store with data, or the bundled sample.
    case dashboard

    /// - Parameters:
    ///   - tour: the running tour's phase; nil without a tour. An ended tour shows nothing any more.
    ///   - storeShown: the store is open or the bundled sample shows.
    ///   - phoneRecords: the payments, receipts and cash entries on this iPhone (brief 33: cash entered by hand
    ///     or a receipt is data too). Nil in the bundled sample.
    @MainActor static func choose(tour: TourModel.Phase?, storeShown: Bool,
                                  phoneRecords: Int?) -> MainScreen {
        if let tour, tour != .ended { return .tour }
        guard storeShown else { return .opening }
        if phoneRecords == 0 { return .firstScreen }
        return .dashboard
    }
}
