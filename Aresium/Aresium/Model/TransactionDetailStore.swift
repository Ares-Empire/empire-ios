import Foundation
import Observation

enum RecategorisationMode: String, CaseIterable {
    case switchCategory = "Switch", add = "Add"

    /// The segment's word in the app's language (the raw value is the website's English word).
    nonisolated func title(language: AppLanguage = .current) -> String {
        switch self {
        case .switchCategory: language.string("Switch")
        case .add: language.string("Add")
        }
    }
}

/// A single alert presenter prevents the first alert's dismissal from answering the next question. The shop's other
/// payments are asked in the same words for one payment and a selection (`CategoryQuestionWording`).
enum RecategorisationQuestion: Identifiable {
    case remove(RemoveCurrentQuestion)
    case merchant(id: UUID, wording: CategoryQuestionWording)

    var id: UUID {
        switch self {
        case let .remove(question): question.id
        case let .merchant(id, _): id
        }
    }

    var title: String {
        switch self {
        case let .remove(question): question.title()
        case let .merchant(_, wording): wording.question()
        }
    }

    var message: String? {
        switch self {
        case let .remove(question): question.message()
        case let .merchant(_, wording): wording.message()
        }
    }
}

@MainActor @Observable
final class TransactionDetailStore: CategoryWindow {
    private(set) var detail: TransactionDetail?
    private(set) var isLoading = false
    private(set) var loadError: String?
    private(set) var isSaving = false
    private(set) var saveError: String?
    var showsRecategorisation = false
    /// The change window's picking (Switch's category, Add's extras, categories made or picked here), shared with a
    /// selection's window (`CategoryWindow`, brief 82).
    let picks = CategoryPicks()
    /// After saving: the shop's other payments, asked before the sheet closes.
    private(set) var followUp: MerchantFollowUp?
    /// The receipt joined to this payment (its page's Receipt section).
    private(set) var receipt: LedgerReceipt?
    /// Rename information from the store, including when own names are hidden.
    private(set) var renameInfo: PaymentRenameInfo?
    var canRename: Bool { renameInfo?.canRename == true }
    /// The Receipt section's Edit (brief 33): the receipt's page model, whose edit sheet is open.
    private(set) var receiptEditor: ReceiptPageModel?
    /// Money paid back (brief 203): whether this payment can be linked, its window and the undo bar's offer.
    let paybacks: PaybackLinks
    private let transaction: Transaction
    let dashboardStore: DashboardStore
    private var retryDropCurrent = false
    private var editorRevision: LedgerRevision?
    private var needsEditorReload = false
    private(set) var removeCurrentQuestion: RemoveCurrentQuestion?
    var question: RecategorisationQuestion? {
        if let removeCurrentQuestion { return .remove(removeCurrentQuestion) }
        return followUp.map { .merchant(id: $0.id, wording: $0.wording) }
    }
    private var retryAnsweredRemoval = false

    init(transaction: Transaction, dashboardStore: DashboardStore) {
        self.transaction = transaction
        self.dashboardStore = dashboardStore
        paybacks = PaybackLinks(paymentID: transaction.id, dashboardStore: dashboardStore)
    }

    private var phone: PhoneBackend? { dashboardStore.phone }

    var isSample: Bool { dashboardStore.isSample }

    // MARK: the change window (`CategoryWindow`; the picking and the grid's tiles are shared, brief 82)

    /// The categories offered for this payment's direction (Add leaves out Own transfers and Savings & investing, which
    /// are no extras; one this payment has from before stays, so it can be taken off).
    var offered: [Category] {
        guard let detail else { return [] }
        return (dashboardStore.dashboard?.recategorisationChoices(amount: detail.amount) ?? []).filter {
            mode != .add || picks.list?.isAlwaysThere($0.name) != true || detail.tags.contains($0.name)
        }
    }
    var heading: CategoryWindowHeading? {
        detail.map { CategoryWindowHeading(title: $0.place, current: $0.category, currentColor: $0.categoryColor,
                                           reason: PaymentPage($0).categoryReason) }
    }
    var currentCategory: String? { detail?.category }
    /// In Own transfers or Savings & investing now, or not in euros in any category (brief 425; a switch keeps that).
    var countsOnNoSide: Bool {
        transaction.isForeignCurrency || dashboardStore.countsOnNoSide(category: currentCategory)
    }
    func retryLoad() async { await beginRecategorisationFromRow() }
    func working(_ work: () async throws -> Void) async {
        isSaving = true
        saveError = nil
        defer { isSaving = false }
        do { try await work() } catch { recordSaveError(error) }
    }

    private func recordSaveError(_ error: any Error) {
        needsEditorReload = (error as? BatchChangeError) == .changed
        saveError = error.ledgerFailureMessage
    }

    func handleCategoryOptionsError(_ error: any Error) -> Bool {
        guard (error as? BatchChangeError) == .changed else { return false }
        recordSaveError(error)
        return true
    }

    func checkCategoryOptionsRevision() async throws {
        guard let phone, let editorRevision,
              await phone.ledger.batchObserver().token == editorRevision else { throw BatchChangeError.changed }
    }

    /// Creating a category or changing its availability is a separate edit made in this window. Read what it
    /// changed before binding another save to the new revision.
    func categoryOptionsChanged() async {
        guard let phone, let previous = detail,
              let updated = try? await phone.transactionDetail(id: previous.id), phone === self.phone else { return }
        detail = updated
        if previous.category != updated.category || previous.tags != updated.tags {
            beginRecategorisation(mode: mode)
        } else {
            editorRevision = updated.ledgerRevision
        }
    }

    func categoryColor(for name: String) -> String {
        dashboardStore.dashboard?.categories.first { $0.name == name }?.color ?? detail?.categoryColor ?? "#9ca3af"
    }
    var canSave: Bool {
        guard !isSaving, !newCategory.isMaking, let detail else { return false }
        return mode == .add || (target != nil && target != detail.category)
    }
    var canRetrySave: Bool {
        needsEditorReload ? !isLoading && !isSaving && !newCategory.isMaking : canSave
    }
    var canRemoveCurrent: Bool {
        !isSaving && !newCategory.isMaking && detail?.category != CategoryName.uncategorised
            && extras.contains { $0 != detail?.category && !(detail?.tags.contains($0) ?? false) }
    }

    /// The payment's side: money in is income's, money out spending's (where its window's categories come from).
    var paymentSide: CategorySide? { detail.map { CategorySide(amount: $0.amount) } }

    func load() async {
        guard !isLoading else { return }
        isLoading = true
        loadError = nil
        defer { isLoading = false }
        let phone = phone
        do {
            let loaded: TransactionDetail
            if isSample { loaded = try TransactionDetail.sample(for: transaction) }
            else {
                guard let phone else { throw LedgerError.notFound }
                loaded = try await phone.transactionDetail(id: transaction.id)
                guard phone === self.phone else { return }
            }
            detail = loaded
            if let phone {
                picks.list = try await phone.categories()
                receipt = try? await phone.receipt(joinedTo: loaded.id)
                renameInfo = try await phone.renameInfo(id: loaded.id)
                // The change window's choices come from the dashboard: one made since it was built is offered too.
                await dashboardStore.reloadIfCategoriesChanged()
            }
        } catch {
            guard phone === self.phone else { return }
            loadError = error.ledgerFailureMessage
        }
    }

    /// After the dashboard was built again (a link made, changed or removed here, on a payment opened from a
    /// link, or undone): the payment as it is now, quietly (no spinner), and what it can still link (brief 203).
    /// While the page saves something itself (a name, a category) that save sets the detail; only what it can link is
    /// read again (a move to a transfer category drops its links, brief 202).
    func refresh() async {
        guard detail != nil, let phone = phone else { return }
        if !isLoading, !isSaving, !showsRecategorisation,
           let reloaded = try? await phone.transactionDetail(id: transaction.id) {
            detail = reloaded
        }
        await paybacks.load()
    }

    /// The page's load, which also reads what a rename needs (`renameInfo`). Phone samples use their real temporary
    /// ledger.
    func prepareRename() async {
        if detail == nil { await load() }
    }

    /// The payment this page is for (the row it was opened from).
    var paymentID: String { transaction.id }

    /// The page's name can be edited where it stands (a tap on it or its pen, brief 47): phone mode, a stored bank
    /// payment, own names on (`offersRename`, which the row's long press follows).
    var offersRename: Bool { canRename && dashboardStore.offersRename(for: transaction) }

    /// The page's "All from <name>" line: the payments of the name shown now (a rename on this page moves it), when
    /// there are others (`DashboardStore.shownNameGroup`, as the row's long press and swipe).
    func nameRoute(namePage: String? = nil) -> (route: DashboardRoute, group: PaymentNameGroup)? {
        guard let detail, let key = detail.nameKey ?? transaction.nameKey, key != namePage,
              let group = dashboardStore.shownNameGroup(id: transaction.id, key: key) else { return nil }
        return (DashboardRoute(name: PaymentNameRoute(key: key, title: detail.place)), group)
    }

    /// Saves the chosen scope and rebuilds the dashboard/widget. Errors and busy state mirror category changes.
    func rename(to name: String, scope: PaymentNameScope) async {
        await rename([PaymentNameStep(name: name, scope: scope)])
    }

    /// Saves each step in turn (All N+1 also drops this payment's own name; back to the bank's name may drop two), then
    /// rebuilds the dashboard and the widget once.
    func rename(_ steps: [PaymentNameStep]) async {
        guard canRename, !isSaving, !steps.isEmpty, let phone = phone else { return }
        isSaving = true
        saveError = nil
        defer { isSaving = false }
        do {
            #if DEBUG
            await DebugLaunch.holdWork()
            #endif
            for step in steps { detail = try await phone.rename(id: transaction.id, name: step.name, scope: step.scope) }
            renameInfo = try await phone.renameInfo(id: transaction.id)
            await dashboardStore.reloadAfterTransactionChange()
            dashboardStore.onRenamed?()
        } catch { saveError = error.ledgerFailureMessage }
    }

    /// The change window, in Switch (the category's chip or pen) or in Add (an extra category's chip, brief 47).
    func beginRecategorisation(mode: RecategorisationMode = .switchCategory) {
        guard !choices.isEmpty, !isSaving, let detail else { return }
        picks.begin(mode: countsOnNoSide ? .switchCategory : mode, extras: detail.tags)
        editorRevision = detail.ledgerRevision
        needsEditorReload = false
        saveError = nil
        removeCurrentQuestion = nil
        followUp = nil
        showsRecategorisation = true
    }

    /// A payment row's long press → Change category (brief 41): the change sheet the page's Change opens, at once, with
    /// the same flow after it. It shows the payment as soon as it has loaded, or why it could not, with Retry.
    func beginRecategorisationFromRow() async {
        showsRecategorisation = true
        if detail == nil { await load() }
        guard detail != nil else { return }                      // the sheet shows the load error
        guard !choices.isEmpty else {                            // the page would show no Change either
            showsRecategorisation = false
            return
        }
        beginRecategorisation()
    }

    /// The window's Save.
    func save() async { await save(dropCurrent: false, answeredRemoval: false) }

    func save(dropCurrent: Bool) async {
        await save(dropCurrent: dropCurrent, answeredRemoval: false)
    }

    func answerRemoveCurrent(remove: Bool) async {
        guard removeCurrentQuestion != nil else { return }
        removeCurrentQuestion = nil
        await save(dropCurrent: remove, answeredRemoval: true)
    }

    private func save(dropCurrent: Bool, answeredRemoval: Bool) async {
        guard canSave, let detail, !dropCurrent || (mode == .add && !extras.isEmpty) else { return }
        guard !isSample else {
            saveError = "Not available with sample data"
            return
        }
        let asksRemoval = mode == .add && !dropCurrent && !answeredRemoval && canRemoveCurrent
        retryDropCurrent = dropCurrent
        retryAnsweredRemoval = answeredRemoval
        isSaving = true
        saveError = nil
        defer { isSaving = false }
        let phone = phone
        do {
            guard let phone, let editorRevision else { throw BatchChangeError.changed }
            try await checkCategoryOptionsRevision()
            if asksRemoval {
                removeCurrentQuestion = RemoveCurrentQuestion(category: detail.category, categories: extras)
                return
            }
            let offers = picks.pickedOtherSide.intersection(picks.savedNames)
            let result: SwitchResult
            if mode == .switchCategory, let target {
                result = try await phone.switchCategory(id: detail.id, to: target, expectedRevision: editorRevision,
                                                        offerOnOtherSide: offers)
            } else {
                result = try await phone.saveTags(id: detail.id, categories: extras, dropCurrent: dropCurrent,
                                                  expectedRevision: editorRevision, offerOnOtherSide: offers)
            }
            guard phone === self.phone else { return }
            self.detail = result.detail
            let followUp = result.followUp
            // The merchant's other payments: asked in the open sheet, which closes with the answer.
            if let followUp { self.followUp = followUp } else { showsRecategorisation = false }
            await dashboardStore.reloadAfterTransactionChange()
            if followUp == nil { dashboardStore.onRecategorised?() }
        } catch {
            guard phone === self.phone else { return }
            recordSaveError(error)
        }
    }

    func retrySave() async {
        if needsEditorReload {
            await load()
            if loadError == nil { beginRecategorisation(mode: mode) }
        } else {
            await save(dropCurrent: retryDropCurrent, answeredRemoval: retryAnsweredRemoval)
        }
    }

    /// The Receipt section's Unjoin: the receipt waits for its bank payment again (and counts on its own); a category
    /// this payment took from it goes.
    func unjoinReceipt() async {
        guard let receipt, let phone = phone, !isSaving else { return }
        isSaving = true
        saveError = nil
        defer { isSaving = false }
        do {
            try await phone.unjoin(receipt: receipt.id)
            self.receipt = nil
            await dashboardStore.reloadAfterTransactionChange()
            if let id = detail?.id { detail = try await phone.transactionDetail(id: id) }
        } catch {
            saveError = error.ledgerFailureMessage
        }
    }

    /// The Receipt section's Edit: the check window filled from the joined receipt (`ReceiptPageModel.beginEdit`). After
    /// a change the dashboard is built again and this page shows the payment as it is now (a new total or day may have
    /// unjoined the receipt).
    func editReceipt() async {
        guard let receipt, let phone = phone, !isSaving else { return }
        saveError = nil
        let editor = ReceiptPageModel(id: receipt.id, phone: phone) { [weak self] in await self?.receiptChanged() }
        receiptEditor = editor
        await editor.beginEdit()
        if editor.editing == nil {
            saveError = editor.problem
            receiptEditor = nil
        }
    }

    func closeReceiptEditor() {
        receiptEditor?.endEdit()
        receiptEditor = nil
    }

    private func receiptChanged() async {
        await dashboardStore.reloadAfterTransactionChange()
        guard let phone = phone, let id = detail?.id else { return }
        if let reloaded = try? await phone.transactionDetail(id: id) { detail = reloaded }
        receipt = try? await phone.receipt(joinedTo: id)
    }

    /// The answer to "Also the N other payments from <shop>?" from the dialog: taken at once (so a dismissal that follows
    /// a button finds nothing left to answer), then carried out.
    func answer(_ answer: CategoryFollowUpAnswer) {
        guard let followUp else { return }
        self.followUp = nil
        Task { await finish(followUp, answer: answer) }
    }

    func answerFollowUp(_ answer: CategoryFollowUpAnswer) async {
        guard let followUp else { return }
        self.followUp = nil
        await finish(followUp, answer: answer)
    }

    private func finish(_ followUp: MerchantFollowUp, answer: CategoryFollowUpAnswer) async {
        guard answer != .onlySelected else {
            showsRecategorisation = false
            dashboardStore.onRecategorised?()
            return
        }
        isSaving = true
        defer { isSaving = false }
        do {
            try await followUp.apply(answer)
            showsRecategorisation = false
            await dashboardStore.reloadAfterTransactionChange()
            dashboardStore.onRecategorised?()
        } catch {
            saveError = error.ledgerFailureMessage
        }
    }
}
