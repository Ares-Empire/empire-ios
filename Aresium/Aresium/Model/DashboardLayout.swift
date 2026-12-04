import Foundation
import Observation

/// How the dashboard is laid out (brief 390, owner, 2026-12-04): **Numbers**, one result with income, expenses and the past
/// months, which everybody starts with; **Categories**, three numbers above one list; **Graph**, the dashboard as it was
/// before. This type answers what each layout shows on every page, so no view compares layouts by itself.
nonisolated enum DashboardLayout: String, CaseIterable, Identifiable, Sendable {
    case numbers, categories, graph

    static let standard = DashboardLayout.numbers
    /// In the app's defaults, like the other looks of this iPhone: not in the export.
    static let key = "aresium.layout"
    var id: Self { self }

    /// What a saved value stands for: the standard layout for none and for one this version doesn't know.
    init(saved: String?) { self = saved.flatMap(Self.init(rawValue:)) ?? .standard }

    static func saved(in defaults: UserDefaults = .standard) -> DashboardLayout {
        DashboardLayout(saved: defaults.string(forKey: key))
    }

    func name(_ language: AppLanguage = .current) -> String {
        switch self {
        case .numbers: language.string("Numbers")
        case .categories: language.string("Categories")
        case .graph: language.string("Graph")
        }
    }

    /// What it is, in one line (the chooser).
    func line(_ language: AppLanguage = .current) -> String {
        switch self {
        case .numbers: language.string("The month in three numbers, then the months")
        case .categories: language.string("Three numbers above one list")
        case .graph: language.string("The graph above your categories")
        }
    }

    // MARK: what it shows

    enum Start { case numbers, pages }
    /// What stands above a pair of pages and turns them: the dots, each page then heading itself with its side and total, or
    /// the three numbers.
    enum Head {
        case dots, threeNumbers

        /// The sides in the order their pages lie: as the three numbers name them, income first.
        var sides: [DashboardSide] { self == .dots ? DashboardSide.allCases : [.income, .expenses] }
    }

    /// The start screen: the month in numbers, or Current and Overview with their pages of categories.
    var start: Start { self == .numbers ? .numbers : .pages }

    /// Overview is a page of its own behind the start screen's link, not a side of its switch.
    var overviewIsPage: Bool { self == .numbers }

    /// Overview's and a month's pages stand in for Current and Overview on the start screen, so they offer what those do: the
    /// way to the guide where a side is empty, and the card while no category is chosen.
    var pagesOfferTheStart: Bool { start == .numbers }

    func head(_ scope: DashboardScope) -> Head {
        switch self {
        case .numbers: scope.isMonth ? .threeNumbers : .dots
        case .categories: .threeNumbers
        case .graph: .dots
        }
    }

    /// The graph above a scope's categories.
    func showsGraph(_ scope: DashboardScope) -> Bool {
        switch self {
        case .numbers: !scope.isMonth
        case .categories: false
        case .graph: true
        }
    }

    /// The graph above a category's months and a name's.
    var showsMonthsGraph: Bool { self != .categories }

    /// Whether the graph goes up with its list. `setting`: "Graph moves away when scrolling" (`GraphMotionSetting`), which
    /// only the layout that offers it follows.
    func graphMoves(setting: Bool) -> Bool { offersGraphMotion ? setting : true }

    /// Settings → Dashboard shows "Graph moves away when scrolling".
    var offersGraphMotion: Bool { self == .graph }
}

/// The layout in use: the person's, kept in the app's defaults, or one of its own in memory (DEBUG `-layout`, tests).
@MainActor @Observable
final class LayoutChoice {
    private(set) var layout: DashboardLayout
    @ObservationIgnored private let defaults: UserDefaults?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        layout = .saved(in: defaults)
    }

    /// In memory only.
    init(_ layout: DashboardLayout) {
        defaults = nil
        self.layout = layout
    }

    func use(_ layout: DashboardLayout) {
        guard layout != self.layout else { return }
        self.layout = layout
        defaults?.set(layout.rawValue, forKey: DashboardLayout.key)
    }

    /// The app's own at launch. DEBUG `-layout numbers|categories|graph` shows that one and saves nothing.
    static func forLaunch(arguments: [String] = LaunchArguments.current, defaults: UserDefaults = .standard) -> LayoutChoice {
        #if DEBUG
        if let index = arguments.firstIndex(of: "-layout"), arguments.indices.contains(index + 1),
           let layout = DashboardLayout(rawValue: arguments[index + 1]) {
            return LayoutChoice(layout)
        }
        #endif
        return LayoutChoice(defaults: defaults)
    }
}

/// Settings → Dashboard → "Graph moves away when scrolling" (brief 56 (owner, 2026-10-31): "When scrolling up in the
/// categories under the graph, the graph should move up so categories get more space"): the graph stands at the top of
/// the list it belongs to (the start screen's and a month's categories, a category's months) and goes up with it, so the
/// rows get the screen; scrolling back to the top brings it back. On by default; off, the graph stays above the list as
/// before. Offered in the layout Graph (`DashboardLayout.offersGraphMotion`). Kept like the layout, in the app's defaults
/// (not in the export); the tour takes it when it starts.
nonisolated enum GraphMotionSetting {
    static let key = "aresium.graphMoves"
    static let movesByDefault = true

    /// The saved choice, or on while none is saved.
    static func moves(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: key) == nil ? movesByDefault : defaults.bool(forKey: key)
    }
}
