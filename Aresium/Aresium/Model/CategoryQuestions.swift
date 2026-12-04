import Foundation

nonisolated enum CategoryFollowUpAnswer: Sendable { case all, newPayments, onlySelected }

/// The first Add question, shared by a payment and a selection. Names are the dashboard's localized names.
nonisolated struct RemoveCurrentQuestion: Identifiable, Equatable, Sendable {
    let id = UUID()
    let category: String
    let categories: [String]
    var selection = false

    func title(language: AppLanguage = .current) -> String {
        let current = CategoryName.shown(category, language: language)
        return selection ? language.string("Also remove them from \(current)?")
            : language.string("Also remove from \(current)?")
    }

    func message(language: AppLanguage = .current) -> String {
        let names = CategoryQuestionWording.list(categories, language: language)
        return selection ? language.string("Then they count only under \(names).")
            : language.string("Then it counts only under \(names).")
    }

    func removeTitle(language: AppLanguage = .current) -> String { language.string("Remove") }
    func keepTitle(language: AppLanguage = .current) -> String { language.string("Keep both") }
}

/// The same words for the single window and the selection's window. Extras never imply learning a shop.
nonisolated struct CategoryQuestionWording: Sendable {
    let count: Int
    let selectedCount: Int
    let shopCount: Int
    let shop: String?
    let category: String
    var added: [String] = []
    var removed: [String] = []
    var selection = false
    var learnsMultipleShops = false
    var unsortedCount = 0
    var offersNewPayments: Bool { !changesExtras && (count == 0 || count > unsortedCount) }
    var changesExtras: Bool { !added.isEmpty || !removed.isEmpty }

    static func list(_ names: [String], language: AppLanguage) -> String {
        names.map { CategoryName.shown($0, language: language) }
            .formatted(.list(type: .and).locale(language.locale))
    }

    func question(language: AppLanguage = .current) -> String {
        guard changesExtras else {
            if count == 0 {
                if let shop { return language.string("Also new payments from \(shop)?") }
                return language.string("Also new payments from these shops?")
            }
            if selection { return BatchWording.question(count: count, shops: shopCount, shop: shop, language: language) }
            return language.string("Also the other payments from \(shop ?? "")?")
        }
        let adding = Self.list(added, language: language), removing = Self.list(removed, language: language)
        if let shop, shopCount == 1 {
            if removed.isEmpty { return language.string("Also add \(adding) to the other \(count) payments from \(shop)?") }
            if added.isEmpty { return language.string("Also remove \(removing) from the other \(count) payments from \(shop)?") }
            return language.string("Also add \(adding) and remove \(removing) for the other \(count) payments from \(shop)?")
        }
        if removed.isEmpty { return language.string("Also add \(adding) to the other \(count) payments from these \(shopCount) shops?") }
        if added.isEmpty { return language.string("Also remove \(removing) from the other \(count) payments from these \(shopCount) shops?") }
        return language.string("Also add \(adding) and remove \(removing) for the other \(count) payments from these \(shopCount) shops?")
    }

    func message(language: AppLanguage = .current) -> String? {
        guard !changesExtras, count > 0 else { return nil }
        let shop = learnsMultipleShops ? nil : shop
        // Two of the three buttons take the payments not sorted yet along, so each is named as it is written below.
        if unsortedCount > 0, offersNewPayments {
            let new = newPaymentsTitle(language: language), only = onlyTitle(language: language)
            if let shop { return language.string("New payments from \(shop) and those not sorted yet go there with All and “\(new)”, not with “\(only)”.") }
            return language.string("New payments from these shops and those not sorted yet go there with All and “\(new)”, not with “\(only)”.")
        }
        if let shop { return language.string("With All, new payments from \(shop) go there too.") }
        return language.string("With All, new payments from these shops go there too.")
    }

    func allTitle(language: AppLanguage = .current) -> String {
        language.string("All \(count + selectedCount)")
    }

    func newPaymentsTitle(language: AppLanguage = .current) -> String {
        if count == 0 { return language.string("Also new ones") }
        return selection ? language.string("These and new ones") : language.string("This and new ones")
    }

    func onlyTitle(language: AppLanguage = .current) -> String {
        selection ? language.string("Only these") : language.string("Only this one")
    }
}
