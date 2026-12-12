import Testing
@testable import Aresium

/// The calmer look v3 (the owner, 2026-12-12): the categories' stored colours (the engine's, an own category's) are drawn
/// in one harmonised set of hues, nearest by hue, greys as slate; the data keeps its colours. The set's contrast is in
/// `ReadableTextTests`.
struct CategoryHueTests {
    @Test func theEnginesCategoriesKeepTheirHue() async throws {
        let catalog = try await AresiumEngine.bundledForPhone().catalog()
        let expected: [String: CategoryHue] = [
            "groceries": .green, "cash": .green, "salary": .green, "rent": .indigo, "utilities": .yellow,
            "eating-out": .orange, "coffee-snacks": .amber, "bus-train": .cyan, "internet-phone": .cyan, "travel": .blue,
            "insurance": .blue, "clothes": .magenta, "health": .rose, "gifts": .rose, "car-fuel": .red,
            "subscriptions": .violet, "shopping": .violet, "savings-investing": .teal, "drugstore": .teal,
            "other-income": .lime, "electronics": .slate, "work": .slate, "fees": .slate, "other": .slate
        ]
        for (id, hue) in expected {
            #expect(CategoryHue.of(catalog.look(id).color) == hue, "\(id): \(catalog.look(id).color)")
        }
        #expect(CategoryHue.of(catalog.look(CategoryCatalog.notSorted).color) == .slate)
        #expect(CategoryHue.of(catalog.look(CategoryCatalog.ownTransfers).color) == .slate)
        // The set is used, not collapsed: the default categories spread over most of its hues.
        let used = Set(catalog.defaults.map { CategoryHue.of(catalog.look($0.id).color) })
        #expect(used.count >= 12, "\(used.count) hues")
    }

    @Test func ownCategoriesGetAColourOfTheSet() {
        let hues = OwnCategoryLook.colors.map(CategoryHue.of)
        #expect(!hues.contains(.slate), "\(hues)")
        #expect(Set(hues).count == OwnCategoryLook.colors.count, "each own colour stays told apart: \(hues)")
    }

    @Test func greysNothingAndNonsenseAreSlate() {
        for stored in ["#9CA3AF", "#9ca3af", "9AA6B8", "#FFFFFF", "#000000", "", "#12345", "nonsense", "#GGGGGG"] {
            #expect(CategoryHue.of(stored) == .slate, "\(stored)")
        }
        #expect(CategoryHue.of(nil) == .slate)
    }

    @Test func eachToneIsItsOwnHue() {
        for hue in CategoryHue.allCases where hue != .slate {
            #expect(CategoryHue.of("#" + hue.light) == hue, "\(hue) light")
            #expect(CategoryHue.of("#" + hue.dark) == hue, "\(hue) dark")
        }
    }

    @Test func hueAnglesAreOklch() throws {
        let red = try #require(CategoryHue.oklch("#FF0000"))
        #expect(abs(red.angle - 29.2) < 0.5 && abs(red.chroma - 0.258) < 0.003)
        let blue = try #require(CategoryHue.oklch("0000FF"))
        #expect(abs(blue.angle - 264.1) < 0.5)
        #expect(CategoryHue.oklch("#808080").map { $0.chroma < 0.001 } == true)
    }
}
