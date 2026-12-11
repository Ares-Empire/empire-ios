import Foundation
import Observation
import os

/// The category picker (after an import while no category is chosen, Settings → Categories, the tour's Settings): the
/// default list by group with a toggle each, a field for one's own names; nothing is ticked at first (owner, 2026-10-26).
/// Each row carries how many payments its category has, or would get if ticked (`counts`). Unticking a
/// category with payments asks where they go. Choices are saved per tap; sorting and counts wait until taps stop.
/// The dashboard is refreshed when the picker closes, before returning to it.
@MainActor @Observable
final class CategoryPickerModel {
    /// Unticking a category that has payments: where they go (another ticked category, or Not sorted).
    struct Untick: Identifiable, Equatable {
        struct Target: Identifiable, Equatable {
            let id: String
            let name: String
            let look: CategoryLook
        }
        let id: String
        let name: String
        let look: CategoryLook
        let count: Int
        let targets: [Target]
        let notSortedName: String
        let notSortedLook: CategoryLook
    }

    private(set) var list: PhoneCategoryList?
    var newName = ""
    /// The add row's side (brief 70): spending first; kept while the picker is open, so several of one side go quickly.
    var newSide = CategorySide.spend
    private(set) var problem: String?
    private(set) var notice: String?
    /// What is typed in the search field (brief 387).
    private(set) var query = ""
    /// The text the add row took from the search, so it goes with it.
    @ObservationIgnored private var takenOver: String?
    private(set) var renamingID: String?
    var renameName = ""
    var showsRename = false
    private var renameOriginal = ""
    private(set) var removal: CategoryRemoval?

    var canRename: Bool {
        !isWorking && !renameName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && renameName.trimmingCharacters(in: .whitespacesAndNewlines) != renameOriginal
    }

    func beginRename(_ id: String) {
        guard let list, list.isListed(id), let name = list.name(of: id) else { return }
        if renamingID != id { renameName = name }
        renamingID = id
        renameOriginal = name
        showsRename = true
    }

    func cancelRename() { renamingID = nil; renameName = "" }

    func rename() async {
        guard !isWorking, let id = renamingID,
              renameName.trimmingCharacters(in: .whitespacesAndNewlines) != renameOriginal else { return }
        await work {
            self.problem = nil
            self.notice = nil
            try await self.phone.rename(id, to: self.renameName)
            self.cancelRename()
            try await self.sidesChanged()
        }
    }

    func useOriginalName(_ id: String) async {
        await work {
            self.problem = nil
            self.notice = nil
            try await self.phone.rename(id, to: nil)
            self.cancelRename()
            try await self.sidesChanged()
        }
    }

    func askToRemove(_ id: String) async {
        await work {
            try await self.flushPending()
            guard let list = self.list, !CategoryCatalog.alwaysThere.contains(id), list.isChosen(id),
                  let name = list.name(of: id) else { return }
            self.removal = CategoryRemoval(id: id, name: name, count: try await self.phone.paymentCount(in: id))
        }
    }

    func cancelRemoval() { removal = nil }

    func remove() async {
        guard let removal else { return }
        self.removal = nil
        await work {
            self.problem = nil
            self.notice = nil
            try await self.phone.unchoose(removal.id, moveTo: nil, sorting: false)
            try await self.selectionChanged()
            try await self.flushPending()
        }
    }

    private(set) var isWorking = false
    private(set) var untick: Untick?
    /// Category id → payments (`PhoneBackend.categoryCounts`): in it now, or for a default one not ticked, how many it
    /// would get. Counted at the start and after every change.
    private(set) var counts: [String: Int] = [:]
    @ObservationIgnored private var workTail: Task<Bool, Never>?
    @ObservationIgnored private var debounce: Task<Void, Never>?
    @ObservationIgnored private var pendingSort = false
    @ObservationIgnored private var pendingDashboard = false
    @ObservationIgnored private var workCount = 0
    @ObservationIgnored let phone: PhoneBackend
    /// At closing, after all changes: the dashboard is built again before it is shown.
    @ObservationIgnored private let changed: () async -> Void
    /// How long the taps must stop before the sort runs. Batching tests suspend the injected sleep and flush
    /// explicitly, so a busy machine never decides the result.
    @ObservationIgnored private let settle: Duration
    @ObservationIgnored private let sleep: @MainActor (Duration) async throws -> Void

    /// The scheduled settle, so cancellation can be awaited independently of a sort (tests).
    var scheduledSettle: Task<Void, Never>? { debounce }

    init(phone: PhoneBackend, settle: Duration = .milliseconds(500),
         sleep: @escaping @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
         changed: @escaping () async -> Void) {
        self.phone = phone
        self.settle = settle
        self.sleep = sleep
        self.changed = changed
    }

    var groups: [CategoryGroup] { PickerTiming.measure("picker.groups") { list?.groups ?? [] } }
    var custom: [CategoryGroup.Item] { list?.custom ?? [] }
    /// The ones the person ticked (Savings & investing is always there and counts as none of them).
    var chosenCount: Int { ChosenCategory.ticked(list?.chosen ?? []) }

    /// The search field's text. While no category has the typed name, the add row below holds it.
    func search(_ text: String) {
        guard text != query else { return }
        query = text
        problem = nil
        notice = nil
        if findsNothing {
            newName = searched
            takenOver = searched
        } else if let taken = takenOver {
            if newName == taken { newName = "" }
            takenOver = nil
        }
    }

    /// What is searched for; empty while nothing is typed.
    var searched: String { CategorySearch.typed(query) }

    /// The groups with what the search finds in them, or all of them.
    var shownGroups: [CategoryGroup] {
        guard !searched.isEmpty else { return groups }
        return groups.compactMap { group in
            var found = group
            found.items = group.items.filter(finds)
            return found.items.isEmpty ? nil : found
        }
    }

    var shownCustom: [CategoryGroup.Item] { searched.isEmpty ? custom : custom.filter(finds) }

    var findsNothing: Bool { !searched.isEmpty && list != nil && shownGroups.isEmpty && shownCustom.isEmpty }

    private func finds(_ item: CategoryGroup.Item) -> Bool {
        CategorySearch.matches(searched, shown: item.name, id: item.id, catalog: list?.catalog)
    }

    /// The number a row shows; nil at 0 (and so while there are no payments).
    func count(of id: String) -> Int? {
        counts[id].flatMap { $0 > 0 ? $0 : nil }
    }

    /// The default categories not ticked that payments waiting as Not sorted fit into, as the rows count them (`counts`),
    /// in the list's order. The button above the list ticks them (brief 387), also when others are ticked; with nothing
    /// ticked Done asks about them too (brief 215).
    var fitting: [String] {
        groups.flatMap(\.items).filter { !$0.chosen && (counts[$0.id] ?? 0) > 0 }.map(\.id)
    }

    /// The question on Done with nothing ticked (brief 215): showing now, and how many categories it names (kept as
    /// asked, so its words never change while it goes).
    var asksToUseFitting = false
    private(set) var fittingAsked = 0

    /// Nothing is ticked and some categories fit: the way out is Done, which asks.
    var asksOnDone: Bool { chosenCount == 0 && !fitting.isEmpty }

    /// Done in a picker that closes (after an import, or from the dashboard's card): with nothing ticked and categories
    /// the payments fit into, it asks first (`asksToUseFitting`); true when it may close now.
    func closes() async -> Bool {
        guard await flush() else { return false }
        // Done tapped before the numbers were first counted: count them now rather than close without asking.
        if chosenCount == 0 && counts.isEmpty { await loadCounts() }
        guard asksOnDone else { return true }
        fittingAsked = fitting.count
        asksToUseFitting = true
        return false
    }

    /// The question's Use: every category in `fitting` ticked, the waiting payments sorted into them, and the
    /// dashboard built again; true once done (the picker then closes).
    func useFitting() async -> Bool {
        let ticked = await tickFitting()
        return await flush() && ticked
    }

    /// The button's tap: every category in `fitting` ticked, and the payments sorted a moment later as after any tick.
    @discardableResult
    func tickFitting() async -> Bool {
        let ids = fitting
        guard !ids.isEmpty else { return true }
        return await work {
            self.problem = nil
            for id in ids { try await self.phone.choose(id, sorting: false) }
            try await self.selectionChanged()
        }
    }

    /// Some row shows a number: the picker says what the numbers mean.
    var showsCounts: Bool {
        PickerTiming.measure("picker.showsCounts") { (groups.flatMap(\.items) + custom).contains { count(of: $0.id) != nil } }
    }

    func load() async {
        do { publishList(try await phone.categories()) }
        catch { problem = error.ledgerFailureMessage }
        await loadCounts()
    }

    /// The numbers help to choose but are not needed for it: when they cannot be counted, none show (never old ones).
    private func loadCounts() async {
        let interval = PickerTiming.begin("loadCounts")
        defer { interval.end() }
        do {
            let value = try await phone.categoryCounts()
            PickerTiming.measure("counts.publish") { if counts != value { counts = value } }
        }
        catch {
            if !counts.isEmpty { counts = [:] }
            Self.log.error("the picker's numbers were not counted: \(String(describing: error), privacy: .public)")
        }
    }

    private static let log = Logger(subsystem: "de.ares-empire.aresium", category: "categories")

    /// Ticks or unticks a category. Unticking one with payments asks first (`untick`). Savings & investing is always
    /// there: its tick stays.
    func toggle(_ id: String) async {
        guard !CategoryCatalog.alwaysThere.contains(id) else { return }
        let interval = PickerTiming.begin("toggle")
        defer { interval.end() }
        await work {
            guard let list = self.list else { return }
            self.problem = nil
            if !list.isChosen(id) {
                // Update the tick before waiting for storage; queued actions preserve tap order.
                self.list = PhoneCategoryList(catalog: list.catalog,
                    chosen: list.chosen + [ChosenCategory(id: id, order: (list.chosen.map(\.order).max() ?? -1) + 1)])
                try await self.phone.choose(id, sorting: false)
                try await self.selectionChanged()
                return
            }
            // The count must include choices made in the preceding burst.
            try await self.flushPending()
            let count = try await self.phone.paymentCount(in: id)
            if count == 0 {
                try await self.phone.unchoose(id, moveTo: nil, sorting: false)
                try await self.selectionChanged()
            } else {
                let targets = list.listedIDs.filter { $0 != id }.compactMap { other in
                    list.name(of: other).map { Untick.Target(id: other, name: $0, look: list.look(of: other)) }
                }
                self.untick = Untick(id: id, name: list.name(of: id) ?? id, look: list.look(of: id), count: count,
                                targets: targets, notSortedName: list.notSortedName,
                                notSortedLook: list.look(of: CategoryCatalog.notSorted))
            }
        }
    }

    /// The answer from the dialog: taken at once (so the dialog's dismissal that follows finds nothing to cancel), then
    /// carried out.
    func resolve(moveTo target: String?) {
        guard let untick else { return }
        self.untick = nil
        Task {
            await work {
                try await self.phone.unchoose(untick.id, moveTo: target, sorting: false)
                try await self.selectionChanged()
            }
        }
    }

    /// The answer to "where do its payments go?": another category, or nil for Not sorted.
    func resolveUntick(moveTo target: String?) async {
        guard let untick else { return }
        self.untick = nil
        await work {
            try await self.phone.unchoose(untick.id, moveTo: target, sorting: false)
            try await self.selectionChanged()
        }
    }

    func cancelUntick() { untick = nil }

    /// Adds one's own category from the field (ticked), on the side the add row shows.
    func addCustom() async { await addCustom(side: newSide) }

    /// Adds one's own category from the field (ticked).
    func addCustom(side: CategorySide) async {
        guard !isWorking else { return }
        problem = nil
        let typed = newName
        await work {
            self.notice = nil
            let result = try await self.phone.useCategory(named: typed, side: side, sorting: false)
            self.newName = ""
            switch result.outcome {
            case .made, .ticked: try await self.selectionChanged()
            case .offered: try await self.sidesChanged()
            case .existing: self.publishList(try await self.phone.categories())
            }
            self.notice = result.message(name: self.list?.name(of: result.id) ?? typed)
        }
    }

    /// One's own category's side line (brief 70): where it is offered. Its payments stay where they are; while it holds
    /// payments of the side it leaves, it stays offered there too (`PhoneBackend.setSide`).
    func setSide(_ side: CategorySide, of id: String) async {
        guard list?.side(of: id) != side else { return }
        await work {
            self.problem = nil
            try await self.phone.setSide(side, of: id)
            try await self.sidesChanged()
        }
    }

    /// "Also for money in" (or out) on a ticked category's row (brief 70): offered for the other direction too, or not.
    func setOtherSide(_ on: Bool, for id: String) async {
        guard let list, list.isChosen(id), !list.isTransfer(id), list.hasOtherSide(id) != on else { return }
        await work {
            self.problem = nil
            try await self.phone.setOtherSide(on, for: id)
            try await self.sidesChanged()
        }
    }

    /// Done and Back await the same queue as taps, including a tap whose save is still under way.
    @discardableResult
    func flush() async -> Bool {
        let interval = PickerTiming.begin("close-or-settle")
        defer { interval.end() }
        debounce?.cancel()
        debounce = nil
        return await work {
            try await self.flushPending()
            if self.pendingDashboard {
                let interval = PickerTiming.begin("changed")
                await self.changed()
                interval.end()
                self.pendingDashboard = false
            }
        }
    }

    private func publishList(_ value: PhoneCategoryList?) {
        PickerTiming.measure("list.publish") { if list != value { list = value } }
    }

    /// A side changed: the rows show it at once and the dashboard is built again when the picker closes. Nothing is
    /// sorted again (a side decides only where a category is offered).
    private func sidesChanged() async throws {
        publishList(try await phone.categories())
        pendingDashboard = true
    }

    private func selectionChanged() async throws {
        let value = try await phone.categories()
        publishList(value)
        pendingSort = true
        pendingDashboard = true
        debounce?.cancel()
        debounce = Task { [weak self, sleep, settle] in
            do { try await sleep(settle) }
            catch { return }
            guard let self else { return }
            await self.settleSelection()
        }
    }

    /// The settle updates the picker and storage while leaving the covered dashboard alone. Closing uses `flush`.
    @discardableResult
    func settleSelection() async -> Bool {
        let interval = PickerTiming.begin("settled-flush")
        defer { interval.end() }
        return await work { try await self.flushPending() }
    }

    /// Called only inside the serial work queue. A cancelled wait never cancels a sort already in progress.
    private func flushPending() async throws {
        guard pendingSort else { return }
        try await phone.sort()
        try await phone.refresh()
        await loadCounts()
        pendingSort = false
    }

    @discardableResult
    private func work(_ action: @escaping () async throws -> Void) async -> Bool {
        let previous = workTail
        workCount += 1
        if !isWorking { isWorking = true }
        let task = Task { @MainActor in
            _ = await previous?.value
            defer {
                self.workCount -= 1
                let working = self.workCount > 0
                if self.isWorking != working { self.isWorking = working }
            }
            do {
                try await action()
                return true
            } catch {
                self.problem = error.ledgerFailureMessage
                self.publishList(try? await self.phone.categories())
                return false
            }
        }
        workTail = task
        return await task.value
    }

}

/// Settings → Aresium : export (one JSON file through the share sheet), restore from an export (only into
/// an empty store), and "Delete Aresium data on this iPhone".
@MainActor @Observable
final class PhoneDataModel {
    /// A file ready for the share sheet.
    struct ExportFile: Identifiable {
        let id = UUID()
        let url: URL
    }

    private(set) var exportFile: ExportFile?
    private(set) var message: String?
    private(set) var problem: String?
    private(set) var isWorking = false
    /// Settings opens on Imports (brief 426d: Numbers' way there while no payment counts); Settings clears it.
    var opensImports = false
    @ObservationIgnored private let holder: PhoneStoreHolder
    @ObservationIgnored private let directory: URL
    private static let log = Logger(subsystem: "de.ares-empire.aresium", category: "phone-data")

    /// - Parameter directory: where an export waits for the share sheet (a temporary folder; deleted afterwards).
    init(holder: PhoneStoreHolder,
         directory: URL = FileManager.default.temporaryDirectory.appending(path: "Aresium-export", directoryHint: .isDirectory)) {
        self.holder = holder
        self.directory = directory
    }

    /// The open phone store (a new one after "Delete Aresium data on this iPhone").
    var phone: PhoneBackend? { holder.phone }

    /// Restoring is possible only while the store holds no data.
    var canRestore: Bool {
        guard let phone, phone.restoredPaymentCountAwaitingRefresh == nil else { return false }
        return phone.summary.isEmpty
    }

    /// Writes the export (`Aresium-<date>.json`) for the share sheet.
    func export() async {
        guard !isWorking else { return }
        isWorking = true
        problem = nil
        defer { isWorking = false }
        do {
            guard let phone else { throw LedgerError.notFound }
            let export = try await phone.export()
            guard phone === self.phone else { return }
            try? FileManager.default.removeItem(at: directory)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                    attributes: [.protectionKey: FileProtectionType.complete])
            let url = directory.appending(path: export.fileName)
            try export.encoded().write(to: url, options: [.atomic, .completeFileProtection])
            exportFile = ExportFile(url: url)
        } catch {
            guard let message = error.ledgerFailureMessage else { return }
            Self.log.error("export failed: \(String(describing: error), privacy: .public)")
            problem = message
        }
    }

    /// The share sheet closed: the file leaves the app's temporary folder (the person has their copy, or none).
    func exportClosed() {
        exportFile = nil
        try? FileManager.default.removeItem(at: directory)
    }

    /// Restores an export the person picked; nothing changes unless all of it is good.
    func restore(from url: URL) async {
        guard !isWorking else { return }
        isWorking = true
        problem = nil
        message = nil
        defer { isWorking = false }
        do {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let data = try Data(contentsOf: url)
            guard let phone else { throw LedgerError.notFound }
            try await phone.restore(data)
            guard phone === self.phone else { return }
            await holder.dashboard.reloadAfterTransactionChange()
            guard phone === self.phone else { return }
            let count = phone.restoredPaymentCountAwaitingRefresh ?? phone.summary.payments
            message = String(localized: "Restored: \(count) payments.")
            problem = phone.restoreRefreshProblem ?? holder.dashboard.error
        } catch {
            problem = error.ledgerFailureMessage
        }
    }

    /// Deletes Aresium's data on this iPhone (after the person confirmed); the app starts again with an empty store.
    func deleteAll() async {
        guard !isWorking else { return }
        isWorking = true
        problem = nil
        message = nil
        defer { isWorking = false }
        do { try await holder.deleteLocalData() }
        catch { problem = error.localizedDescription }
    }
}
