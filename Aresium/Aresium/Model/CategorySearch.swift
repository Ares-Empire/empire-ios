import Foundation

/// Finding a category by its name (brief 387), in Settings → Categories and in the window that changes a category. A
/// category is found by the name it shows and, when it is one of Aresium's own, by its original name in both languages:
/// somebody who renamed Rent to "Flat", or uses the app in German, still finds it by typing "Rent". How a name matches is
/// the name search's (`NameSearch.matches`); a name that isn't on the screen only counts from the start of a word, so
/// "ren" doesn't show Fees for its German "Gebühren".
nonisolated enum CategorySearch {
    /// The change window shows the field from this many categories on; fewer are seen at a glance.
    static let leastInWindow = 12

    /// What was typed, without the spaces around it; empty: no search.
    static func typed(_ query: String) -> String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The typed text in the language's own quotation marks: “Beekeeping”, „Bienenzucht“.
    static func quoted(_ text: String, language: AppLanguage = .current) -> String {
        (language.locale.quotationBeginDelimiter ?? "“") + text + (language.locale.quotationEndDelimiter ?? "”")
    }

    static func matches(_ query: String, shown: String, id: String?, catalog: CategoryCatalog?) -> Bool {
        if NameSearch.matches(query, names: [shown]) { return true }
        guard let original = id.flatMap({ catalog?.category($0)?.name }) else { return false }
        return NameSearch.matches(query, names: [original.en, original.de], wordStarts: true)
    }

    static func prompt(language: AppLanguage = .current) -> String { language.string("Search categories") }

    static func noMatch(_ query: String, language: AppLanguage = .current) -> String {
        language.string("No category found for “\(typed(query))”.")
    }
}
