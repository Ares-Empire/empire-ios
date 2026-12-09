import Foundation
import Testing
@testable import Arestia

@MainActor
struct HomeActionsTests {
    @Test func tileOrderCombinesModesAndScenes() {
        let modes = [
            FlatMode(id: "idle", label: "Idle", active: false, tile: 3),
            FlatMode(id: "cooking", label: "Cooking", active: true, tile: 2),
        ]
        let scenes = [FlatScene(id: "idle", label: "Sample scene", tile: 1)]
        let actions = HomeActions(modes: modes, scenes: scenes)
        #expect(actions.tiles.map(\.id) == ["scene:idle", "mode:idle"])
    }

    @Test func untiledModesAndScenesAreHidden() throws {
        let modes = [
            FlatMode(id: "cooking", label: "Cooking", active: true, tile: 1),
            FlatMode(id: "breeze", label: "Breeze", active: false, devices: ["fan:test"]),
        ]
        let scenes = [
            try Flat.decode(FlatScene.self, ["id": "lights_out", "devices": ["light:test"], "tile": NSNull()]),
            FlatScene(id: "close", label: "Close", devices: ["rollo:test"]),
            FlatScene(id: "lamp", label: "Lamp", tile: 2),
        ]
        let actions = HomeActions(modes: modes, scenes: scenes)
        #expect(actions.tiles.map(\.id) == ["scene:lamp"])

        let withoutTiledScene = HomeActions(modes: modes, scenes: Array(scenes.dropLast()))
        #expect(withoutTiledScene.tiles.isEmpty)
    }

    @Test func legacyFlatdKeepsItsInactiveModesAndAllScenesInOrder() {
        let modes = [
            FlatMode(id: "mode_b", label: "B", active: false),
            FlatMode(id: "mode_c", label: "C", active: true),
            FlatMode(id: "mode_a", label: "A", active: false),
        ]
        let scenes = [FlatScene(id: "scene_b", label: "B"), FlatScene(id: "scene_a", label: "A")]
        let actions = HomeActions(modes: modes, scenes: scenes)
        #expect(actions.tiles.map(\.actionID) == ["mode_b", "mode_a", "scene_b", "scene_a"])
    }

    @Test func modeAndSceneDecodePresentNullAndMissingTileFields() throws {
        for value in [7 as Any?, NSNull(), nil] {
            var object: [String: Any] = ["id": "sample"]
            object["tile"] = value
            let mode = try Flat.decode(FlatMode.self, object)
            let scene = try Flat.decode(FlatScene.self, object)
            #expect(mode.tile == value as? Int)
            #expect(scene.tile == value as? Int)
            #expect(mode.hasTileKey == (value != nil))
            #expect(scene.hasTileKey == (value != nil))
            #expect(try JSONDecoder().decode(FlatMode.self, from: JSONEncoder().encode(mode)) == mode)
        }
        let scene = try Flat.decode(FlatScene.self, ["id": "sample", "tile": NSNull()])
        let layout = HomeActions(modes: [], scenes: [scene])
        #expect(layout.tiles.isEmpty)
    }
}
