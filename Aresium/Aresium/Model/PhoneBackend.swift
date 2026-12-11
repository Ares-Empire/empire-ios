import Foundation
import Observation
import os

/// After a Switch: the payment's new detail and the question about the merchant's other payments.
struct SwitchResult {
    let detail: TransactionDetail
    var followUp: MerchantFollowUp?
    var undo: BatchUndo? = nil
}

/// The shop's other payments after Switch or an extras change. Switch moves eligible non-manual rows; extras
/// change only additions/removals, regardless of their primary source. `wording` is shared with selections.
struct MerchantFollowUp: Identifiable {
    let id = UUID()
    let shop: String
    let category: String
    let count: Int
    var unsortedCount = 0
    var added: [String] = []
    var removed: [String] = []
    let applyAnswer: (CategoryFollowUpAnswer) async throws -> Void

    func apply(_ answer: CategoryFollowUpAnswer = .all) async throws { try await applyAnswer(answer) }

    var wording: CategoryQuestionWording {
        CategoryQuestionWording(count: count, selectedCount: 1, shopCount: 1, shop: shop, category: category,
                                added: added, removed: removed, unsortedCount: unsortedCount)
    }
}

/// One file's import : how many payments were new, already there, sorted, and waiting for a category.
nonisolated struct PhoneImportResult: Equatable, Sendable {
    let name: String
    var added = 0
    var already = 0
    var marked = 0
    var skippedBookedCount = 0
    var deleted = false
    var replayedAttempt = false
    var sorted = 0
    var waiting = 0
    var account: String?
    /// The stored account's id (`AccountKey`), including when the file produced only a statement break.
    var accountID: String?
    var error: EngineError?
    /// An unknown CSV: the guessed layout, which the person confirms before the file is read.
    var layoutGuess: LayoutGuess?
    /// An unknown CSV: the engine's ways of reading it, best first, for "Does this look right?" (empty: the column
    /// check).
    var readings: [FileReading] = []
    /// A file read with a layout the person confirmed (an unknown bank), when that layout may be sent to us: the result
    /// offers to send it (`BankOutbox`).
    var bankFormat: BankFormat?
    /// The payments this file added, so its sorted and not sorted can be counted again later (`PhoneBackend.recount`).
    var newIDs: [String] = []
    /// Waiting card receipts that joined one of this file's payments.
    var receiptsJoined = 0

    var failed: Bool { error != nil || deleted }

    mutating func record(_ counts: AddedPayments, account id: String) {
        added = counts.added
        already = counts.already
        marked = counts.marked
        skippedBookedCount = counts.skippedBookedCount
        newIDs = counts.newIDs
        account = counts.accountName
        accountID = id
    }

    var displayMessage: String { displayMessage(language: .current) }

    func displayMessage(language: AppLanguage) -> String {
        if deleted { return language.string("\(name): This import has been deleted.") }
        if let error { return "\(name): \(error.description(language: language))" }
        if layoutGuess != nil { return language.string("\(name): check its columns") }
        return language.string("\(name): \(added) new · \(already) already there")
    }
}

/// The words for imports (English here, German in the catalog).
nonisolated enum ImportWording {
    /// The engine's bank-file error codes (aresium/src/engine/readers/table.ts → `BankFileErrorCode`), in plain words.
    static func bankFileProblem(_ code: String, language: AppLanguage = .current) -> String {
        switch code {
        case "zip": language.string("This ZIP file is damaged or packed in a way Aresium can't read.")
        case "zipLimit": language.string("This ZIP file is too big: over 50 MB unpacked or 2,000 files.")
        case "zipEncrypted": language.string("This ZIP file is protected with a password. Export the bank file without one.")
        case "zipAccounts": language.string("This ZIP file holds more than one account. Export one account at a time.")
        case "zipNoBankFile": language.string("There is no bank file in this ZIP file.")
        case "zipLayout": language.string("A file in this ZIP needs its columns checked. Unzip it and import that file on its own.")
        case "xlsx": language.string("This Excel file could not be read. Export it as CSV, or save it again as .xlsx.")
        case "xls": language.string("Old Excel files (.xls) can't be read. Export as CSV, or save it as .xlsx.")
        case "empty": language.string("The file is empty.")
        case "noTable": language.string("No table of payments was found in this file.")
        case "headerMismatch": language.string("The columns of this file don't match its saved layout.")
        case "camt": language.string("This XML file is not a bank statement Aresium can read.")
        case "mt940": language.string("This MT940 file could not be read.")
        default: language.string("This file could not be read.")
        }
    }

    /// "12 new · 3 already there · 10 sorted · 2 not sorted" (and how many files failed); "not sorted" is the name the
    /// dashboard shows for payments without a category (`CategoryName`).
    static func summary(_ results: [PhoneImportResult], language: AppLanguage = .current) -> String {
        let added = results.reduce(0) { $0 + $1.added }, already = results.reduce(0) { $0 + $1.already }
        let sorted = results.reduce(0) { $0 + $1.sorted }, waiting = results.reduce(0) { $0 + $1.waiting }
        let failed = results.filter(\.failed).count
        var line = language.string("\(added) new · \(already) already there · \(sorted) sorted · \(waiting) not sorted")
        let joined = results.reduce(0) { $0 + $1.receiptsJoined }
        if joined > 0 { line += " · " + language.string("\(joined) receipts joined") }
        if failed > 0 { line += " · " + language.string("\(failed) files failed") }
        return line
    }

    /// Bookings the files had but could not be read (brief 426e), as a line of its own under the summary, in the warning
    /// tone (brief 426d); nil when every booking was read.
    static func unread(_ results: [PhoneImportResult], language: AppLanguage = .current) -> String? {
        let skipped = results.reduce(0) { $0 + $1.skippedBookedCount }
        guard skipped > 0 else { return nil }
        return language.string("\(skipped) bookings couldn't be read.")
    }
}

/// The dashboard, a payment's detail, Switch, Add and imports from the phone's own store (`PhoneLedger`)
/// and the shared engine (`AresiumEngine`), nothing over the network. Also the phone-only work the new screens use:
/// categories, the merchant question, layouts, export and restore.
@MainActor @Observable
final class PhoneBackend {
    @ObservationIgnored let ledger: PhoneLedger
    @ObservationIgnored let engine: AresiumEngine
    /// What the store holds, for the first screen and Settings; refreshed after every change.
    private(set) var summary = LedgerSummary()
    private(set) var catalog: CategoryCatalog?
    /// Published preference; all stored names survive switching it off.
    private(set) var ownNames: Bool

    func setOwnNames(_ enabled: Bool) {
        defaults.set(enabled, forKey: Self.ownNamesKey)
        ownNames = enabled
    }
    /// Published preference; the links themselves stay whichever way it is set.
    private(set) var subtractPaybacks: Bool

    func setSubtractPaybacks(_ enabled: Bool) {
        defaults.set(enabled, forKey: Self.subtractPaybacksKey)
        subtractPaybacks = enabled
    }

    var dashboardPreferences: DashboardPreferences {
        DashboardPreferences(ownNames: ownNames, subtractPaybacks: subtractPaybacks)
    }
    /// Today as `YYYY-MM-DD` for the dashboard (tests pin it).
    @ObservationIgnored var today: () -> String = { LedgerExport.day(.now) }
    /// "Is this the same payment?" for waiting card receipts, found after a bank import (`matchWaitingReceipts`): asked
    /// once each, after the category picker when both are due (ContentView presents them).
    var receiptQuestions: [ReceiptQuestion] = []
    /// A write that invalidates questions can finish while an offer is being assembled.
    @ObservationIgnored var receiptQuestionRevision = 0
    @ObservationIgnored var answeringReceiptQuestions: Set<UUID> = []
    @ObservationIgnored private var runningImportWork: Set<UUID> = []
    private(set) var importEdit: ImportEdit?
    private(set) var restoreRefreshProblem: String?
    private(set) var restoredPaymentCountAwaitingRefresh: Int?
    @ObservationIgnored var admissionDidChange: (() async -> Void)?

    static let learnedVersionKey = "aresium.phone.learnedEngineVersion"
    /// The app's own sorting besides the engine's: raised when a change here sorts stored payments differently, so they
    /// are sorted once after the update, whether or not the engine changed. 1: Savings & investing is always there
    /// (brief 387); purchases waiting as Not sorted because it was unticked move there.
    static let sortingRevision = 1
    static let sortingRevisionKey = "aresium.phone.sortingRevision"
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private(set) var isEnded = false
    @ObservationIgnored private let engineVersion: () throws -> String
    private static let storageLog = Logger(subsystem: "de.ares-empire.aresium", category: "storage")

    init(ledger: PhoneLedger, engine: AresiumEngine, defaults: UserDefaults = .standard,
         engineVersion: @escaping () throws -> String = PhoneBackend.bundledEngineVersion) {
        self.ledger = ledger
        self.engine = engine
        self.defaults = defaults
        self.ownNames = defaults.object(forKey: Self.ownNamesKey) as? Bool ?? true
        self.subtractPaybacks = defaults.object(forKey: Self.subtractPaybacksKey) as? Bool ?? true
        self.engineVersion = engineVersion
    }

    /// Stop main-actor writes before the holder waits for the ledger's executor.
    func end() { isEnded = true }

    /// Reads the engine's categories and the store's numbers; call once after opening.
    func load() async throws {
        let catalog = try await engine.catalog()
        self.catalog = catalog
        await ledger.configurePaybacks(catalog: catalog)
        try await refreshAfterSortingIfNeeded()
        _ = try await runImportWork { _ in true }
        try await refresh()
    }

    private func refreshAfterSortingIfNeeded() async throws {
        try checkActive()
        do {
            try await sortIfNeeded()
        } catch {
            if error is CancellationError || error as? LedgerError == .ended { throw error }
            try checkActive()
            Self.storageLog.error("the store sort stays due: \(String(describing: type(of: error)), privacy: .public) \(String(describing: error), privacy: .private)")
        }
        try await refresh()
        try checkActive()
    }

    private func sortIfNeeded() async throws {
        let version = try engineVersion()
        let rebuild = defaults.string(forKey: Self.learnedVersionKey) != version
        let due = defaults.integer(forKey: Self.sortingRevisionKey) < Self.sortingRevision
        guard rebuild || due else { return }
        // Keep old rules and add current keys from manual corrections for shops without a saved rule.
        if rebuild { try await ledger.rebuildMerchantRules(engine: engine) }
        try await sort()
        // A launch or restore cut short leaves the unfinished sort due at the next launch.
        try checkActive()
        if rebuild { defaults.set(version, forKey: Self.learnedVersionKey) }
        if due { defaults.set(Self.sortingRevision, forKey: Self.sortingRevisionKey) }
    }

    private func checkActive() throws {
        guard !isEnded else { throw LedgerError.ended }
        try Task.checkCancellation()
    }

    /// The bundle revision, rather than the engine API's version (which can stay the same across key changes).
    nonisolated static func bundledEngineVersion() throws -> String {
        guard let url = Bundle.main.url(forResource: "engine-version", withExtension: "txt") else {
            throw EngineError.missingBundle
        }
        return try String(contentsOf: url, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func refresh() async throws {
        let interval = PickerTiming.begin("refresh")
        defer { interval.end() }
        let observer = await ledger.batchObserver()
        for _ in 0..<3 {
            let token = observer.token
            let value = try await ledger.summary()
            guard !isEnded else { throw LedgerError.ended }
            let published = observer.publish(at: token) {
                PickerTiming.measure("summary.publish") { if summary != value { summary = value } }
                restoredPaymentCountAwaitingRefresh = nil
            }
            if published { return }
        }
        throw BatchChangeError.changed
    }

    /// The person's categories as the screens and the dashboard name them, in the app's language.
    func categories(language: AppLanguage = .current) async throws -> PhoneCategoryList {
        let catalog = try await catalogValue()
        return PhoneCategoryList(catalog: catalog, chosen: try await ledger.chosen(), language: language)
    }

    var hasChosenCategories: Bool { summary.tickedCategories > 0 }

    // MARK: AresiumBackend

    #if DEBUG
    enum Work: Equatable { case dashboard, detail, change, importFiles, restore, restoreRefresh, saveReceipt, updateReceipt, answerReceipt, refreshReceiptAnswer, joinReceipt }
    @ObservationIgnored var beforeWork: ((Work) async throws -> Void)?
    @ObservationIgnored var beforeReceiptJoin: ((LedgerReceipt, String) async throws -> Void)?
    @ObservationIgnored var beforeSort: (() async throws -> Void)?
    /// `-sampleAccounts failure` (brief 426d): every dashboard carries these accounts, as the engine sends a failure.
    @ObservationIgnored var accountsFailure: AccountsProjection?
    #endif

    func dashboard(language: AppLanguage = .current) async throws -> Dashboard {
        #if DEBUG
        try await beforeWork?(.dashboard)
        if let accountsFailure {
            var dashboard = try await buildDashboard(language: language)
            dashboard.accounts = accountsFailure
            return dashboard
        }
        #endif
        return try await buildDashboard(language: language)
    }

    private func buildDashboard(language: AppLanguage = .current) async throws -> Dashboard {
        let catalog = try await catalogValue()
        for _ in 0..<3 {
            do {
                return try await ledger.dashboard(engine: engine, catalog: catalog, language: language, today: today(),
                                                  preferences: dashboardPreferences)
            } catch BatchChangeError.changed { try checkActive() }
        }
        throw BatchChangeError.changed
    }

    func transactionDetail(id: String) async throws -> TransactionDetail {
        #if DEBUG
        try await beforeWork?(.detail)
        #endif
        return try await buildDetail(id: id)
    }

    private func buildDetail(id: String) async throws -> TransactionDetail {
        let observer = await ledger.batchObserver()
        for _ in 0..<3 {
            let token = observer.token
            var detail = try await ledger.namedDetail(id: id, engine: engine, catalog: catalogValue(), language: .current, enabled: ownNames)
            let dashboard = try await buildDashboard()
            guard token == dashboard.ledgerRevision, token == observer.token else { continue }
            detail.applyDashboard(from: dashboard)
            let links = try await ledger.storedPaybackLinks(for: id, matching: dashboard)
            guard token == observer.token else { continue }
            if detail.amount < 0 {
                let active = detail.paidBackBy ?? []
                let dormant = links.filter { link in !active.contains { $0.payment == link.payment } }
                if !dormant.isEmpty { detail.paidBackBy = active + dormant }
            } else {
                let active = detail.paysBack ?? []
                let dormant = links.filter { link in !active.contains { $0.payment == link.payment } }
                if !dormant.isEmpty { detail.paysBack = active + dormant }
            }
            detail.ledgerRevision = token
            return detail
        }
        throw BatchChangeError.changed
    }

    /// Moves the payment by hand and asks before changing what its shop teaches when there is a conflict.
    func switchCategory(id: String, to category: String, expectedRevision: LedgerRevision? = nil,
                        offerOnOtherSide: Set<String> = []) async throws -> SwitchResult {
        #if DEBUG
        try await beforeWork?(.change)
        #endif
        return try await changeCategory(id: id, to: category, extras: nil,
                                        expectedRevision: expectedRevision, offerOnOtherSide: offerOnOtherSide)
    }

    private func changeCategory(id: String, to category: String, extras: [String]?,
                                expectedRevision: LedgerRevision?, offerOnOtherSide: Set<String>) async throws -> SwitchResult {
        let result: BatchChangeResult
        if let extras {
            let list = try await categories()
            guard let payment = try await ledger.countedPayment(id) else { throw LedgerError.notFound }
            let kept = extras.compactMap { list.name(of: $0) }
            let removed = payment.extraCategories.filter { !extras.contains($0) }.compactMap { list.name(of: $0) }
            result = try await batch(ids: [id], action: .editCategories(added: [category] + kept, removed: removed,
                                        dropCurrent: payment.category.flatMap { list.name(of: $0) }),
                                     expectedRevision: expectedRevision, offerOnOtherSide: offerOnOtherSide)
        } else {
            result = try await batch(ids: [id], action: .switchCategory(category),
                                     expectedRevision: expectedRevision, offerOnOtherSide: offerOnOtherSide)
        }
        let detail = try await buildDetail(id: id)
        let followUp = result.followUp.map { question in
            MerchantFollowUp(shop: question.shop ?? detail.place, category: question.category, count: question.count,
                             unsortedCount: question.unsortedCount) {
                _ = try await question.apply($0)
            }
        }
        return SwitchResult(detail: detail, followUp: followUp, undo: result.undo)
    }

    /// Add's saved answer. Promoting an extra shares Switch's mutation, learning and follow-up code above.
    func saveTags(id: String, categories names: [String], dropCurrent: Bool, expectedRevision: LedgerRevision,
                  offerOnOtherSide: Set<String> = []) async throws -> SwitchResult {
        #if DEBUG
        try await beforeWork?(.change)
        #endif
        let observer = await ledger.batchObserver()
        guard observer.token == expectedRevision else { throw BatchChangeError.changed }
        let list = try await categories()
        let stored = try await ledger.countedPayment(id)
        let dashboard = try await buildDashboard()
        guard dashboard.ledgerRevision == expectedRevision else { throw BatchChangeError.changed }
        guard let payment = stored else { throw LedgerError.notFound }
        let becameUncategorised = dashboard.effectivelyUncategorisedPayments.contains(id)
        // Own transfers and Savings & investing are never added as an extra; one a payment has from before may stay.
        let ids = try names.map { name in
            guard let id = list.id(named: name),
                  !CategoryCatalog.alwaysThere.contains(id) || payment.extraCategories.contains(id)
            else { throw LedgerError.notFound }
            return id
        }
        // The first one picked becomes its category; an extra that is always there came from before and stays an extra.
        if dropCurrent || payment.category == nil || becameUncategorised,
           let first = ids.firstIndex(where: { !CategoryCatalog.alwaysThere.contains($0) }) {
            var extras = ids
            extras.remove(at: first)
            return try await changeCategory(id: id, to: names[first], extras: extras,
                                            expectedRevision: expectedRevision, offerOnOtherSide: offerOnOtherSide)
        }
        let added = zip(names, ids).filter { !payment.extraCategories.contains($0.1) && payment.category != $0.1 }.map(\.0)
        let removed = payment.extraCategories.filter { !ids.contains($0) }.compactMap { list.name(of: $0) }
        let result = try await batch(ids: [id], action: .editCategories(added: added, removed: removed, dropCurrent: nil),
                                     expectedRevision: expectedRevision, offerOnOtherSide: offerOnOtherSide)
        let detail = try await buildDetail(id: id)
        let followUp = result.followUp.map { question in
            MerchantFollowUp(shop: payment.place, category: question.category, count: question.count,
                             added: added, removed: removed) { _ = try await question.apply($0) }
        }
        return SwitchResult(detail: detail, followUp: followUp)
    }

    /// Reads each file with the engine (and the layouts the person confirmed), stores the payments that are new, then
    /// sorts: all payments in one `sortPayments` call (the own-transfer rules look across them), applied to the new
    /// ones and to the ones it affects (`PhoneLedger.applySort`).
    func importFiles(_ files: [ImportFile]) async throws -> [PhoneImportResult] {
        try await importFiles(attempts: files.map { ImportAttempt(file: $0) })
    }

    func importFiles(attempts: [ImportAttempt]) async throws -> [PhoneImportResult] {
        #if DEBUG
        try await beforeWork?(.importFiles)
        #endif
        var results: [PhoneImportResult] = []
        let layouts = try await ledger.layouts()
        let confirmed = Set(layouts.map(PhoneLedger.layoutID))
        for attempt in attempts {
            try checkActive()
            let file = attempt.file
            var result = PhoneImportResult(name: file.name)
            do {
                if let (record, added) = try await ledger.recordedImport(attempt.id) {
                    result.record(added, account: record.account)
                    result.replayedAttempt = true
                } else {
                    let read = try await engine.readBankFile(file.data, layouts: layouts)
                    try checkActive()
                    if let guess = read.needsLayout {
                        result.layoutGuess = guess
                        result.readings = await readings(of: file, layouts: layouts)
                    } else {
                        let account = AccountKey.account(for: read)
                        let added = try await ledger.add(read, account: account, fileName: file.name, attemptID: attempt.id)
                        if !read.transactions.isEmpty || read.statementProblems?.isEmpty == false {
                            result.record(added, account: account.id)
                        }
                        // A file read with a layout the person confirmed may offer to send its format.
                        if read.format == "csv", read.bank == nil, let layout = read.layout,
                           confirmed.contains(PhoneLedger.layoutID(layout)) {
                            result.bankFormat = await bankFormat(of: layout, read: read)
                        }
                    }
                }
            } catch LedgerError.importDeleted {
                result.deleted = true
            } catch let error as EngineError {
                result.error = error
            }
            results.append(result)
        }
        let attempts = Set(attempts.map(\.id))
        let round = try await runImportWork { $0.importID.map(attempts.contains) ?? false }
        results = try await recount(results)
        for payment in round.joined.values {
            if let index = results.firstIndex(where: { $0.newIDs.contains(payment) }) { results[index].receiptsJoined += 1 }
        }
        try await refresh()
        return results
    }

    /// The work is removed only after its sort and receipt round finish. Failure leaves it due across a launch.
    private func runImportWork(_ includes: (ImportFollowUp) -> Bool) async throws -> ReceiptMatchRound {
        let due = try await ledger.pendingImportWork().filter { includes($0) && !runningImportWork.contains($0.id) }
        guard !due.isEmpty else { return ReceiptMatchRound() }
        let ids = Set(due.map(\.id))
        runningImportWork.formUnion(ids)
        defer { runningImportWork.subtract(ids) }
        do {
            try checkActive()
            let fresh = Set(due.filter { $0.kind == .sortAndMatch }.flatMap(\.paymentIDs))
            try await sort(fresh: fresh)
            let round = fresh.isEmpty ? ReceiptMatchRound() : try await matchWaitingReceipts(among: fresh)
            try checkActive()
            try await ledger.finishImportWork(ids)
            return round
        } catch {
            if error is CancellationError || error as? LedgerError == .ended { throw error }
            Self.storageLog.error("import follow-up stays due: \(String(describing: error), privacy: .private)")
            return ReceiptMatchRound()
        }
    }

    func setImportLeftOut(_ id: UUID, to leftOut: Bool, token: LedgerRevision? = nil) async throws {
        try checkActive()
        guard try await ledger.setImportLeftOut(id, to: leftOut, token: token) else { return }
        await finishImportEdit(removing: [])
    }

    func setTypedBalance(_ balance: TypedBalance?, accountID: String, matching token: LedgerRevision) async throws -> Bool {
        try checkActive()
        return try await ledger.setTypedBalance(balance, accountID: accountID, today: today(), matching: token)
    }

    func deletionPlan(_ id: UUID) async throws -> ImportDeletionPlan {
        try await ledger.deletionPlan(id, engine: engine, catalog: catalogValue(), today: today())
    }

    func deleteImport(_ id: UUID, plan: ImportDeletionPlan) async throws {
        try checkActive()
        let removed = try await ledger.deleteImport(id, plan: plan)
        await finishImportEdit(removing: removed)
    }

    func mergePlan(_ id: String, keeping candidate: String) async throws -> ImportMergePlan {
        try await ledger.mergePlan(id, keeping: candidate, engine: engine, catalog: catalogValue(), today: today())
    }

    func answerImportMark(_ id: String, keeping candidate: String?, plan: ImportMergePlan? = nil) async throws {
        try checkActive()
        let confirmed: ImportMergePlan?
        if let plan { confirmed = plan }
        else if let candidate { confirmed = try await mergePlan(id, keeping: candidate) }
        else { confirmed = nil }
        let removed = try await ledger.answerImportMark(id, keeping: candidate, plan: confirmed)
        await finishImportEdit(removing: removed)
    }

    private func finishImportEdit(removing removed: Set<String>) async {
        receiptQuestionRevision &+= 1
        importEdit = ImportEdit(removed: removed)
        await admissionDidChange?()
        if !receiptQuestions.isEmpty, let counted = try? await ledger.countedPayments() {
            receiptQuestions = receiptQuestions.compactMap { question in
                var question = question
                question.options.removeAll { !counted.ids.contains($0.id) }
                return question.options.isEmpty ? nil : question
            }
        }
        do { try await refresh() } catch {
            Self.storageLog.error("could not refresh after import edit: \(String(describing: error), privacy: .private)")
        }
    }

    /// No category chosen yet: what an import adds waits as Not sorted, so the category picker follows it.
    var waitsForCategories: Bool { !hasChosenCategories }

    /// Each file's new payments counted as sorted or not as the store holds them now.
    func recount(_ results: [PhoneImportResult]) async throws -> [PhoneImportResult] {
        let sorted = try await ledger.sortedImportPaymentIDs()
        return PickerTiming.measure("import.recount") {
            return results.map { result in
                var file = result
                file.sorted = file.newIDs.filter(sorted.contains).count
                file.waiting = file.newIDs.count - file.sorted
                return file
            }
        }
    }

    // MARK: sorting

    /// Sorts with the engine and applies it: every payment in `fresh`, the unsorted ones, and those whose own-transfer
    /// status changed. Returns the new categories of `fresh`.
    @discardableResult
    func sort(fresh: Set<String> = []) async throws -> [String: String?] {
        #if DEBUG
        try await beforeSort?()
        #endif
        let interval = PickerTiming.begin("sort")
        defer { interval.end() }
        return try await ledger.sort(engine: engine, catalog: catalogValue(), fresh: fresh, today: today())
    }

    // MARK: categories (the picker)

    /// Ticks a default category; payments not sorted yet are sorted again with it.
    func choose(_ id: String, sorting: Bool = true) async throws {
        try await ledger.choose(id)
        if sorting { try await sort() }
        try await refresh()
    }

    /// Adds one's own category (ticked).
    @discardableResult
    func addCustom(named typed: String, side: CategorySide) async throws -> String {
        let name = try await categories().checkedName(typed)
        let id = "custom-" + UUID().uuidString.lowercased()
        try await ledger.choose(id, name: name, side: side.rawValue)
        try await refresh()
        return id
    }

    /// One path for every New category field: make, reuse, offer on this side, or tick a default and sort its waiting payments.
    func useCategory(named typed: String, side: CategorySide, sorting: Bool = true) async throws -> CategoryUse {
        let list = try await categories()
        guard let id = try list.reusableID(named: typed) else {
            return CategoryUse(id: try await addCustom(named: typed, side: side), outcome: .made, alsoOffered: nil)
        }
        if !list.isListed(id) {
            try await choose(id, sorting: sorting)
            if let home = list.side(of: id), home != side { try await setOtherSide(true, for: id) }
            let updated = try await categories()
            let also = updated.hasOtherSide(id) ? updated.side(of: id).map { $0 == .spend ? CategorySide.income : .spend } : nil
            return CategoryUse(id: id, outcome: .ticked, alsoOffered: also)
        }
        if let home = list.side(of: id), home != side, !list.hasOtherSide(id) {
            try await setOtherSide(true, for: id)
            return CategoryUse(id: id, outcome: .offered, alsoOffered: side)
        }
        return CategoryUse(id: id, outcome: .existing, alsoOffered: nil)
    }

    /// Defaults keep an optional personal name in their existing chosen entry; nil restores the catalog's name.
    func rename(_ id: String, to typed: String?) async throws {
        let list = try await categories()
        guard list.isListed(id) else { throw LedgerError.notFound }
        if let typed {
            try await ledger.rename(id, to: list.checkedName(typed, excluding: id))
        } else {
            guard !ChosenCategory.isCustom(id) else { throw LedgerError.emptyName }
            try await ledger.rename(id, to: nil)
        }
        try await refresh()
    }

    /// Changes one's own home side, keeping the old direction offered while it still holds payments.
    func setSide(_ side: CategorySide, of id: String) async throws {
        try await ledger.setSide(side, of: id)
        try await refresh()
    }

    /// Widens or narrows a chosen category's menu. Transfers already belong to both directions.
    func setOtherSide(_ on: Bool, for id: String) async throws {
        let list = try await categories()
        guard list.isChosen(id), !list.isTransfer(id) else { throw LedgerError.notFound }
        try await ledger.setOtherSide(on, for: id)
        try await refresh()
    }

    func paymentCount(in id: String) async throws -> Int { try await ledger.paymentCount(in: id) }

    /// The picker's numbers, category id → payments (no entry for none): a ticked category, or one's own, the payments in
    /// it now; a default category not ticked, how many of the payments waiting as Not sorted the engine would sort into
    /// it if it were ticked. That is one dry run of the sorting with every default category besides the chosen ones;
    /// nothing is stored. An estimate: ticked alone, a category can get a few more (a learned shop whose own category
    /// stays unticked then falls back to the shop list).
    func categoryCounts() async throws -> [String: Int] {
        let interval = PickerTiming.begin("categoryCounts")
        defer { interval.end() }
        return try await ledger.categoryCounts(engine: engine, catalog: catalogValue(), today: today())
    }

    /// What the engine would sort each payment waiting as Not sorted into, ticked or not (brief 387: the quick sort's
    /// suggestions): the dry run behind the picker's numbers, payment by payment.
    func sortingSuggestions() async throws -> (fits: [String: String], linked: Set<String>) {
        try await ledger.sortingSuggestions(engine: engine, catalog: catalogValue(), today: today())
    }

    /// Unticks a category (never one that is always there); its payments go to `target` (or Not sorted, then sorted again with the rest of the list).
    @discardableResult
    func unchoose(_ id: String, moveTo target: String?, sorting: Bool = true) async throws -> BatchUndo {
        guard !CategoryCatalog.alwaysThere.contains(id), try await categories().isChosen(id)
        else { throw LedgerError.notFound }
        let token = try await ledger.unchooseWithUndo(id, moveTo: target, sorting: sorting, engine: engine,
                                                       catalog: catalogValue(), today: today())
        try await refresh()
        return BatchUndo(token: token, phone: self)
    }

    // MARK: layouts

    /// The file read with a layout the person is building (the column check's preview).
    func preview(_ file: ImportFile, layout: CsvLayout) async throws -> [BankTxn] {
        try await engine.read(file.data, with: layout).transactions
    }

    /// The engine's readings of an unknown CSV; none when the engine could not offer any (the column check then).
    private func readings(of file: ImportFile, layouts: [CsvLayout]) async -> [FileReading] {
        do { return try await engine.readings(file.data, layouts: layouts) }
        catch {
            Self.log.error("no readings for an unknown file: \(String(describing: error), privacy: .public)")
            return []
        }
    }

    /// A confirmed layout as it may be sent to us (`shareableLayout`), or nil when it may not: then the result offers
    /// nothing, and only the engine's reason is logged (never a value from the file).
    private func bankFormat(of layout: CsvLayout, read: BankFile) async -> BankFormat? {
        do {
            switch try await engine.shareableLayout(layout) {
            case let .shareable(shared):
                return BankFormat(layout: shared, key: BankFormat.key(of: layout), suggestion: read.bank?.name ?? layout.name)
            case let .notShareable(reason):
                Self.log.notice("a confirmed layout is not offered for sending: \(reason, privacy: .public)")
                return nil
            }
        } catch {
            Self.log.error("shareableLayout failed: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    private static let log = Logger(subsystem: "de.ares-empire.aresium", category: "formats")

    /// Saves a layout the person confirmed from a guess (never a known bank's: that would freeze it).
    func saveLayout(_ layout: CsvLayout) async throws {
        try await ledger.saveLayout(layout)
        try await refresh()
    }

    // MARK: export and restore

    func export() async throws -> LedgerExport { try await ledger.export() }

    /// Restores an export's file into the empty store (checked first, all or nothing).
    func restore(_ data: Data) async throws {
        #if DEBUG
        try await beforeWork?(.restore)
        #endif
        let export = try LedgerExport.decode(data)
        let catalog = try await catalogValue()
        try export.validate(catalog: catalog)
        try checkActive()
        defaults.removeObject(forKey: Self.learnedVersionKey)
        defaults.removeObject(forKey: Self.sortingRevisionKey)
        try await ledger.restore(export, catalog: catalog)
        restoredPaymentCountAwaitingRefresh = export.payments.count
        restoreRefreshProblem = nil
        // The backup is restored as soon as the ledger saves. Keep follow-up failures separate.
        do { try await sortIfNeeded() }
        catch { restoreRefreshProblem = String(localized: "Restored. Sorting will be retried.") }
        for _ in 0..<2 {
            do {
                #if DEBUG
                try await beforeWork?(.restoreRefresh)
                #endif
                try await refresh()
                return
            } catch {
                // A retry can recover the display. Keep any unrelated sorting warning.
            }
        }
        restoreRefreshProblem = String(localized: "Restored. The display could not refresh.")
    }

    private func catalogValue() async throws -> CategoryCatalog {
        if let catalog { return catalog }
        let catalog = try await engine.catalog()
        self.catalog = catalog
        return catalog
    }
}

/// Stored payments → the engine's input, and a payment → its detail. Pure, so tests pin them.
nonisolated enum PhoneDashboard {
    static func input(payments: [LedgerPayment], list: PhoneCategoryList, today: String,
                      receipts: [LedgerReceipt] = [], subtractPaybacks: Bool = true,
                      phoneLedger: EnginePhoneLedger? = nil) -> DashboardSourceInput {
        let named = Dictionary(list.sortingIDs.compactMap { id in list.name(of: id).map { (id, $0) } },
                               uniquingKeysWith: { first, _ in first })
        let transactions = payments.map { payment in
            SourcePayment(id: payment.id, externalId: payment.externalId, accountId: payment.account,
                          date: payment.bookingDate,
                          amount: payment.amountValue, currency: payment.currency,
                          balance: payment.balance.flatMap(Double.init), description: payment.text,
                          counterparty: payment.counterparty, city: nil, raw: payment.raw,
                          category: payment.category.flatMap { named[$0] },
                          tags: payment.extraCategories.compactMap { named[$0] },
                          paysBack: payment.sourcePaybacks,
                          categorySource: payment.categorySource)
        }
        // Always the receipts, even none: the dashboard then carries the Cash page's `cash` (brief 32).
        return DashboardSourceInput(transactions: transactions, categories: list.sourceCategories, today: today,
                                    receipts: receipts.map { source($0, named: named) },
                                    subtractPaybacks: subtractPaybacks ? nil : false, phoneLedger: phoneLedger)
    }

    /// A receipt or cash entry as the engine counts it: in euros (a cash receipt in another currency with the euro
    /// amount typed for it); a card receipt in another currency keeps its currency, and the engine leaves it out until
    /// it is joined. A hand entry never carries a payment (the engine would drop it as joined).
    static func source(_ receipt: LedgerReceipt, named: [String: String]) -> SourceReceipt {
        let euros = receipt.euros
        let manual = receipt.kind == .manual
        return SourceReceipt(id: receipt.id, date: receipt.date, total: euros ?? receipt.totalValue,
                             currency: euros == nil ? receipt.currency : ReceiptAmount.euro, method: receipt.method,
                             category: receipt.category.flatMap { named[$0] }, shop: receipt.shop,
                             paymentId: manual ? nil : receipt.paymentID, direction: receipt.direction,
                             kind: receipt.kind,
                             paidFrom: receipt.method == .cash && receipt.direction == .out ? receipt.paidFrom : nil)
    }

    /// Each bank payment's row gets its text (brief 99: the quick sort shows a name's purpose lines), its account's
    /// name (brief 387: "Not counted" shows which side of a transfer it is).
    static func addBankDetails(to dashboard: inout Dashboard, payments: [LedgerPayment], accounts: [LedgerAccount]) {
        let names = Dictionary(accounts.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        dashboard.accountNames = names
        let stored = Dictionary(payments.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for index in dashboard.transactions.indices where dashboard.transactions[index].receiptId == nil {
            guard let payment = stored[dashboard.transactions[index].id] else { continue }
            dashboard.transactions[index].purpose = payment.text
            dashboard.transactions[index].accountName = names[payment.account]
        }
    }

    /// The dashboard's own name and look for payments without a category (the engine's `UNCATEGORISED`).
    static let uncategorised = (name: "Uncategorised", color: "#9ca3af")

    static func detail(_ payment: LedgerPayment, account: LedgerAccount?, list: PhoneCategoryList) -> TransactionDetail {
        let category = payment.category.flatMap { list.name(of: $0) }
        return TransactionDetail(
            id: payment.id, place: payment.place, amount: payment.amountValue, currency: payment.currency,
            bookingDate: payment.bookingDate, valueDate: payment.valueDate, balance: payment.balance.flatMap(Double.init),
            category: category ?? uncategorised.name,
            categoryColor: payment.category.map { list.look(of: $0).color } ?? uncategorised.color,
            tags: payment.extraCategories.compactMap { list.name(of: $0) },
            categorySource: category == nil ? nil : payment.categorySource.rawValue, categorized: category != nil,
            description: payment.text, counterparty: payment.counterparty, account: account?.name, iban: account?.iban,
            source: payment.source,
            externalId: payment.externalId, raw: payment.raw ?? .null)
    }
}
