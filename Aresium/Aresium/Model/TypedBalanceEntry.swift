import Foundation
import Observation

/// A balance as a person types it (brief 426d, the typed-balance sheet): euros with an optional sign, the app's
/// language's separators or the other's. Strict, as it writes money into the ledger: digits with "," or "." as the
/// decimal separator, thousands grouped in threes by ",", "." or a space, one sign at the start (or right after a
/// leading "€"), "€" only at the start or the end; anything else is refused.
nonisolated enum TypedBalanceAmount {
    /// The ledger's limit for a typed balance (`TypedBalance.validate`).
    static let limit = 9_007_199_254_740_991

    /// The spaces a number may group its thousands with: a plain one, a no-break one, a narrow no-break one.
    private static let spaces: Set<Character> = [" ", "\u{a0}", "\u{202f}"]
    private static let signs: Set<Character> = ["-", "−", "+"]

    /// "1.234,56", "1,234.56", "1 234,56", "-120,5", "−80", "+50", "0", "€ 62,00", "-€62", "62 €" in cents; nil when it
    /// is no amount.
    static func cents(_ text: String) -> Int? {
        // Around the number: one sign at the start, and "€" either at the start (before or after the sign, a space after
        // it allowed: "-€62", "€ -62") or at the end ("62 €").
        var rest = Substring(text.trimmingCharacters(in: .whitespacesAndNewlines))
        var negative = false
        var signed = false
        if let first = rest.first, signs.contains(first) {
            negative = first != "+"
            signed = true
            rest.removeFirst()
        }
        if rest.first == "€" {
            rest = rest.dropFirst().drop { spaces.contains($0) }
            if !signed, let first = rest.first, signs.contains(first) {
                negative = first != "+"
                rest.removeFirst()
            }
        } else if rest.last == "€" {
            rest = rest.dropLast()
            while let last = rest.last, spaces.contains(last) { rest.removeLast() }
        }
        // The number: digits, "," and ".", and a space only as a thousands separator ("€" anywhere else is refused).
        let number = String(rest.map { spaces.contains($0) ? " " : $0 })
        guard !number.isEmpty, number.allSatisfy({ ($0.isASCII && $0.isNumber) || $0 == "," || $0 == "." || $0 == " " })
        else { return nil }
        // The last "," or "." with one or two digits after it is the decimal one; any other separator groups thousands.
        var whole = Substring(number), fraction = Substring("")
        var decimal: Character?
        if let last = number.lastIndex(where: { $0 == "," || $0 == "." }) {
            let after = number[number.index(after: last)...]
            if (1...2).contains(after.count) {
                whole = number[..<last]
                fraction = after
                decimal = number[last]
            }
        }
        guard !whole.isEmpty, fraction.allSatisfy(\.isNumber), let groups = grouped(whole, decimal: decimal) else { return nil }
        guard groups.count <= 14, let euros = Int(groups), let part = Int(fraction.padding(toLength: 2, withPad: "0",
                                                                                            startingAt: 0))
        else { return nil }
        let cents = euros * 100 + part
        guard cents <= limit else { return nil }
        return negative ? -cents : cents
    }

    /// The whole euros' digits; nil when a separator (",", "." or a space) groups them other than in threes, is the
    /// decimal one too, or follows a first group of 0 ("0.125" is no thousands).
    private static func grouped(_ whole: Substring, decimal: Character?) -> String? {
        let separators = Set(whole.filter { !$0.isNumber })
        guard !separators.isEmpty else { return String(whole) }
        guard separators.count == 1, let separator = separators.first, separator != decimal else { return nil }
        let parts = whole.split(separator: separator, omittingEmptySubsequences: false)
        guard let first = parts.first, (1...3).contains(first.count), first.first != "0",
              parts.dropFirst().allSatisfy({ $0.count == 3 })
        else { return nil }
        return parts.joined()
    }

    /// An amount for the field, in the app's language and without the currency: "1234,56", "-41,10" / "-41.10".
    static func field(_ cents: Int, language: AppLanguage = .current) -> String {
        ReceiptAmount.field(Double(cents) / 100, language: language)
    }
}

/// The typed-balance sheet (brief 426d, council item 10), from an account row's "Type balance" or its pen: the balance in
/// euros (a sign allowed), the day (today unless the person picks an earlier one; never after today), Save, and Remove
/// while the account has a typed balance. One typed balance per account: the sheet opens on the saved one.
///
/// It writes through `DashboardStore.setTypedBalance` with the ledger revision the page showed when it opened, so a
/// change meanwhile (an import, another window) is refused, never overwritten: the sheet says so, the page and the sheet
/// load again, and what the person typed stays for a second Save.
@MainActor @Observable
final class TypedBalanceModel: Identifiable {
    enum Work: Equatable { case save, remove }

    let id = UUID()
    let accountID: String
    /// The account's name, as the page shows it.
    let name: String
    /// The typed balance saved for the account (nil: none, so no Remove).
    private(set) var existing: TypedBalance?
    private(set) var loaded = false
    var amountText = ""
    var date: Date
    private(set) var working: Work?
    private(set) var problem: String?
    @ObservationIgnored private let store: DashboardStore
    @ObservationIgnored private let now: () -> Date
    private let language: AppLanguage
    /// The ledger revision the page showed as the sheet opened (or after a refusal): the one a write must match.
    @ObservationIgnored private var token: LedgerRevision?
    /// The values once loaded, to tell what the person changed.
    @ObservationIgnored private var start: Values?

    init(accountID: String, name: String, store: DashboardStore, now: @escaping () -> Date = { .now },
         language: AppLanguage = .current) {
        self.accountID = accountID
        self.name = name
        self.store = store
        self.now = now
        self.language = language
        date = now()
    }

    var cents: Int? { TypedBalanceAmount.cents(amountText) }
    var day: String { ReceiptDay.day(date) }
    /// The last day the date picker offers: today.
    var latestDate: Date { max(now(), date) }

    /// What Save still waits for, in one line; nil when the amount reads.
    var missing: String? {
        if amountText.trimmingCharacters(in: .whitespaces).isEmpty { return language.string("Type the balance.") }
        return cents == nil ? language.string("Type the balance as a number.") : nil
    }

    var canSave: Bool { loaded && token != nil && missing == nil && working == nil && hasChanges }

    /// The amount and the day take edits: once loaded, and not while a save or a remove runs (what is written is what
    /// the fields held at the tap; an edit meanwhile would vanish as the sheet closes).
    var editable: Bool { loaded && working == nil }

    /// Something was typed or changed since the sheet loaded: Cancel asks first, a swipe down is held back.
    var hasChanges: Bool { loaded && values != start }

    private struct Values: Equatable {
        var cents: Int?
        var amount: String
        var day: String
    }

    /// Compared by what they mean: "62,00" and "62" are the same amount.
    private var values: Values {
        let cents = cents
        return Values(cents: cents, amount: cents == nil ? amountText : "", day: day)
    }

    /// The revision shown now and the account's saved typed balance, which fills the fields.
    func load() async {
        token = store.currentLedgerRevision
        await readExisting()
        fill(from: existing)
        start = values
        loaded = true
    }

    /// Keeps the balance; false when it was not saved (`problem` says why).
    func save() async -> Bool {
        guard canSave, let cents else { return false }
        let balance = TypedBalance(day: day, cents: cents)
        guard (try? balance.validate(today: store.phone?.today() ?? ReceiptDay.day(now()))) != nil else {
            problem = language.string("Pick a day up to today.")
            return false
        }
        return await write(balance, .save)
    }

    /// Removes the account's typed balance; false when it was not removed.
    func remove() async -> Bool {
        guard loaded, existing != nil, working == nil else { return false }
        return await write(nil, .remove)
    }

    private func write(_ balance: TypedBalance?, _ work: Work) async -> Bool {
        guard let token else {
            problem = BatchChangeError.unavailable.errorDescription
            return false
        }
        working = work
        problem = nil
        defer { working = nil }
        #if DEBUG
        await DebugLaunch.holdWork()
        #endif
        do {
            try await store.setTypedBalance(balance, accountID: accountID, matching: token)
            return true
        } catch BatchChangeError.changed {
            // The store refused: the data changed after the sheet opened. Nothing was written; the page loads again and
            // the sheet takes the new revision, keeping what was typed.
            problem = language.string("Your data changed meanwhile, so nothing was saved. Check the balance and save again.")
            await store.reloadAfterImport()
            await reloadAfterRefusal()
        } catch LedgerError.notFound {
            problem = language.string("This account is no longer on this iPhone.")
        } catch {
            problem = error.ledgerFailureMessage
        }
        return false
    }

    private func reloadAfterRefusal() async {
        let untouched = !hasChanges
        token = store.currentLedgerRevision
        await readExisting()
        if untouched {
            fill(from: existing)
            start = values
        }
    }

    private func readExisting() async {
        do { existing = try await store.phone?.ledger.account(accountID)?.typedBalance }
        catch { problem = error.ledgerFailureMessage }
    }

    private func fill(from balance: TypedBalance?) {
        guard let balance else {
            amountText = ""
            date = now()
            return
        }
        amountText = TypedBalanceAmount.field(balance.cents, language: language)
        date = ReceiptDay.date(balance.day) ?? now()
    }

    #if DEBUG
    /// Screenshots (`-typedBalanceStale`): the revision as if the data changed after the sheet opened, so Save shows the
    /// store's refusal.
    func debugStale() { token = LedgerRevision(ledger: UUID(), revision: 0) }
    #endif
}
