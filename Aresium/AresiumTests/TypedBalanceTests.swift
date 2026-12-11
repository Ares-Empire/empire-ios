import Foundation
import Testing
@testable import Aresium

/// Brief 426d: the typed-balance sheet: the amount as typed, and its writes through the store (a stale revision is
/// refused and loads again, never overwrites). Made-up statements only.
@MainActor
struct TypedBalanceTests {
    // MARK: - the amount as typed

    @Test(arguments: [("62", 6_200), ("62,5", 6_250), ("62.05", 6_205), ("-41,10", -4_110), ("−41,10", -4_110),
                      ("+50", 5_000), ("0", 0), ("-0,00", 0), ("1.234,56", 123_456), ("1,234.56", 123_456),
                      ("1.000", 100_000), ("62,00 €", 6_200), ("€ 1 234,50", 123_450), ("1.234.567,8", 123_456_780)])
    func aTypedAmountReadsInEitherLanguagesWay(text: String, cents: Int) {
        #expect(TypedBalanceAmount.cents(text) == cents)
    }

    @Test(arguments: ["", " ", "-", "abc", "12a", "1,2,3", "1.23.4", "1..2", "--5", "5-", ",50", "1.234,567",
                      "12,34,56", "100000000000000"])
    func anythingElseIsNoAmount(text: String) {
        #expect(TypedBalanceAmount.cents(text) == nil)
    }

    /// Review of 426d (#2): a space groups thousands only in threes, "€" stands only at the start or the end, in English
    /// and in German style; anything else is refused, never read as other digits.
    @Test(arguments: [("€1,234.56", 123_456), ("-€62.00", -6_200), ("€ -62", -6_200), ("+€ 50", 5_000),
                      ("1 234.56", 123_456), ("€ 1 234 567.89", 123_456_789), ("1,234,567", 123_456_700),
                      ("1 234,56 €", 123_456), ("−1.234,56 €", -123_456), ("-62 €", -6_200), ("62€", 6_200),
                      ("1\u{a0}234,56\u{a0}€", 123_456), ("1\u{202f}234,56", 123_456), (" 62,50 ", 6_250),
                      ("0,50", 50), ("100.000", 10_000_000)])
    func spacesAndTheEuroSignOnlyWhereAmountsHaveThem(text: String, cents: Int) {
        #expect(TypedBalanceAmount.cents(text) == cents)
    }

    @Test(arguments: ["12 34", "1€2", "1€2,50", "1 2 3", "12 34,5", "1 234 56", "1234 567", "62 ,50", "1. 234",
                      "1 234.567,8", "€62€", "6€2", "62 € 5", "€", "- 62", "-€-62", "€+-62", "62-", "1\u{2009}234",
                      "0,125", "0.125", "000.000", "01.234"])
    func misplacedSpacesOrEuroSignsAreNoAmount(text: String) {
        #expect(TypedBalanceAmount.cents(text) == nil)
    }

    @Test func theFieldWritesTheSavedBalanceBack() {
        #expect(TypedBalanceAmount.field(-4_110, language: .english) == "-41.10")
        #expect(TypedBalanceAmount.field(123_456, language: .german) == "1234,56")
        #expect(TypedBalanceAmount.cents(TypedBalanceAmount.field(-4_110, language: .german)) == -4_110)
    }

    // MARK: - the sheet's writes

    @Test func saveTypesABalanceTodayAndTheSheetOpensOnItAgain() async throws {
        let (store, accountID) = try await Self.store()
        let model = TypedBalanceModel(accountID: accountID, name: "Fiktivbank", store: store, now: Self.today,
                                      language: .english)
        await model.load()
        #expect(model.existing == nil && model.day == "2026-10-30" && !model.canSave)
        #expect(model.missing == "Type the balance.")
        model.amountText = "12a"
        #expect(model.missing == "Type the balance as a number." && !model.canSave)
        model.amountText = "12 34"              // no thousands: the sheet's problem line, never €1,234.00
        #expect(model.missing == "Type the balance as a number." && !model.canSave)
        model.amountText = "107,67"
        #expect(model.canSave && model.hasChanges)
        #expect(await model.save())
        let latest = try #require(store.dashboard?.accounts?.latest)
        #expect(latest.totalCents == 10_767 && latest.rows.first?.source == "typed")
        #expect(latest.rows.first?.sourceDay == "2026-10-30")

        let again = TypedBalanceModel(accountID: accountID, name: "Fiktivbank", store: store, now: Self.today,
                                      language: .english)
        await again.load()
        #expect(again.existing == TypedBalance(day: "2026-10-30", cents: 10_767))
        #expect(again.amountText == "107.67" && !again.hasChanges && !again.canSave)
        again.amountText = "107,67"            // the same amount, written the other way: no change
        #expect(!again.hasChanges)
        again.date = try #require(ReceiptDay.date("2026-10-29"))
        #expect(again.canSave)
        #expect(await again.save())
        #expect(store.dashboard?.accounts?.latest.rows.first?.sourceDay == "2026-10-29")
    }

    @Test func aStaleRevisionIsRefusedNotOverwrittenAndTheSecondSaveGoesThrough() async throws {
        let (store, accountID) = try await Self.store()
        let phone = try #require(store.phone)
        let model = TypedBalanceModel(accountID: accountID, name: "Fiktivbank", store: store, now: Self.today,
                                      language: .english)
        await model.load()
        // Another file arrives while the sheet is open: the ledger moves on.
        _ = try await phone.importFiles([PhoneTest.vrBank([("02.10.2026", "Fiktiv Laden", "Einkauf", -500)])])
        model.amountText = "-41,10"
        #expect(await model.save() == false)
        #expect(model.problem == "Your data changed meanwhile, so nothing was saved. Check the balance and save again.")
        #expect(try await phone.ledger.account(accountID)?.typedBalance == nil)
        #expect(model.amountText == "-41,10" && model.hasChanges)
        #expect(await model.save())
        #expect(try await phone.ledger.account(accountID)?.typedBalance == TypedBalance(day: "2026-10-30", cents: -4_110))
    }

    /// Review of 426d (#4): while a save or a remove runs, the amount and the day take no edits (the sheet disables both).
    @Test func theFieldsTakeNoEditsWhileASaveOrARemoveRuns() async throws {
        let (store, accountID) = try await Self.store()
        let model = TypedBalanceModel(accountID: accountID, name: "Fiktivbank", store: store, now: Self.today,
                                      language: .english)
        #expect(!model.editable)
        await model.load()
        #expect(model.editable)
        model.amountText = "50"
        // Fix round 2 of 426d (#6): the write is held on a signal, not caught with a yield. After writing, the store loads
        // the page again; that load waits here until the test lets it on, while the sheet's work still runs.
        let work = PhoneWork(try #require(store.phone))
        func holdTheNextLoad() -> (entered: TestSignal, release: TestSignal) {
            let entered = TestSignal(), release = TestSignal()
            work.intercept[.dashboard] = { entered.send(); await release.wait() }
            return (entered, release)
        }
        let savingHold = holdTheNextLoad()
        let saving = Task { await model.save() }
        await savingHold.entered.wait()
        #expect(model.working == .save && !model.editable)
        savingHold.release.send()
        #expect(await saving.value)
        #expect(model.working == nil && model.editable)

        let saved = TypedBalanceModel(accountID: accountID, name: "Fiktivbank", store: store, now: Self.today,
                                      language: .english)
        await saved.load()
        let removingHold = holdTheNextLoad()
        let removing = Task { await saved.remove() }
        await removingHold.entered.wait()
        #expect(saved.working == .remove && !saved.editable)
        removingHold.release.send()
        #expect(await removing.value)
        #expect(saved.working == nil && saved.editable)
    }

    @Test func removeOnlyForASavedBalanceAndNoDayAfterToday() async throws {
        let (store, accountID) = try await Self.store()
        let model = TypedBalanceModel(accountID: accountID, name: "Fiktivbank", store: store, now: Self.today,
                                      language: .english)
        await model.load()
        #expect(await model.remove() == false)

        model.amountText = "50"
        model.date = try #require(ReceiptDay.date("2026-10-31"))
        #expect(await model.save() == false)
        #expect(model.problem == "Pick a day up to today.")
        #expect(try await store.phone?.ledger.account(accountID)?.typedBalance == nil)
        model.date = try #require(ReceiptDay.date("2026-10-30"))
        #expect(await model.save())

        let saved = TypedBalanceModel(accountID: accountID, name: "Fiktivbank", store: store, now: Self.today,
                                      language: .english)
        await saved.load()
        #expect(saved.existing != nil)
        #expect(await saved.remove())
        #expect(try await store.phone?.ledger.account(accountID)?.typedBalance == nil)
        #expect(store.dashboard?.accounts?.latest.totalCents == nil)
    }

    // MARK: - made-up data

    /// The phone's today (`PhoneCountingTests.backend`), at noon.
    private static func today() -> Date { ReceiptDay.date("2026-10-30") ?? .now }

    /// A store over one made-up statement without balances: its account's balance is unknown until one is typed.
    private static func store() async throws -> (DashboardStore, String) {
        let phone = try await PhoneCountingTests.backend()
        let file = ImportFile(name: "fiktivbank.xml", data: Data("""
            <Document><BkToCstmrStmt><Stmt>
              <Acct><Id><IBAN>DE89370400440532013000</IBAN></Id><Ccy>EUR</Ccy></Acct>
              <Ntry><Amt Ccy="EUR">12.34</Amt><CdtDbtInd>DBIT</CdtDbtInd><BookgDt><Dt>2026-10-02</Dt></BookgDt>
                <AcctSvcrRef>FICT-TB-OUT</AcctSvcrRef><AddtlNtryInf>Fictional books</AddtlNtryInf></Ntry>
            </Stmt></BkToCstmrStmt></Document>
            """.utf8))
        let imported = try #require(try await phone.importFiles([file]).first)
        let accountID = try #require(imported.accountID)
        let store = DashboardStore(phone: phone)
        await store.reload()
        #expect(store.dashboard?.accounts?.latest.totalCents == nil)
        return (store, accountID)
    }
}
