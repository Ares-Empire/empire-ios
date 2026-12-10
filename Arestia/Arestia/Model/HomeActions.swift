/// Which of flatd's modes and scenes appear as tiles on Home.
struct HomeActions {
    struct Entry: Identifiable {
        enum Kind { case mode, scene }

        let kind: Kind
        let actionID: String
        let title: String
        let tile: Int?

        var id: String { (kind == .mode ? "mode:" : "scene:") + actionID }
    }

    let tiles: [Entry]

    init(modes: [FlatMode], scenes: [FlatScene], language: AppLanguage = .current) {
        let entries = modes.filter { !$0.active }.map {
            Entry(kind: .mode, actionID: $0.id, title: FlatWords.modeTitle($0, language: language),
                  tile: $0.tile)
        } + scenes.map {
            Entry(kind: .scene, actionID: $0.id, title: FlatWords.sceneTitle($0, language: language),
                  tile: $0.tile)
        }
        // A null tile is an explicit choice. Check active modes too, even though their buttons are hidden.
        guard modes.contains(where: \.hasTileKey) || scenes.contains(where: \.hasTileKey) else {
            tiles = entries
            return
        }
        tiles = entries.compactMap { entry in entry.tile.map { (order: $0, entry: entry) } }
            .sorted { $0.order < $1.order }.map(\.entry)
    }
}
