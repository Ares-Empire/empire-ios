import Foundation
import Observation
import UIKit

struct ImportBanner: Identifiable {
    let id = UUID()
    var notice: String = ""
    let success: Bool
    var noticeFiles: [String] = []
    var pdfNames: [String] = []
    var isPDFOnly: Bool { !pdfNames.isEmpty && results.isEmpty && notice.isEmpty }

    static func pdfNotice(language: AppLanguage) -> String {
        language.string("Aresium can't read a PDF. Your bank also offers a file it can read.")
    }
    var message: String { message(language: .current) }
    var files: [String] { files(language: .current) }

    func message(language: AppLanguage) -> String {
        if isPDFOnly { return Self.pdfNotice(language: language) }
        return results.isEmpty ? notice : ImportWording.summary(results, language: language)
    }

    /// The bookings the files had but could not be read, as a warning line of its own; nil for none.
    func unread(language: AppLanguage) -> String? { ImportWording.unread(results, language: language) }

    func files(language: AppLanguage) -> [String] {
        results.isEmpty ? noticeFiles : results.map { $0.displayMessage(language: language) }
    }
    /// After a file of an unknown bank was read with the layout the person confirmed: the quiet card that
    /// offers to send its format to us (`BankFormatCard`). While it shows, the result stays until it is answered.
    var share: BankFormatCard?
    /// The import results `message` sums up (empty for other lines), so it can be counted again after the category
    /// picker sorted the payments (`ImportStore.categoriesClosed`).
    var results: [PhoneImportResult] = []
}

/// A CSV whose layout the engine does not know. The person sees its first payments read the engine's ways
/// ("Does this look right?", `FileCheckModel`) and, if none fits, picks the columns; the layout is saved and the file
/// read again.
struct LayoutRequest: Identifiable {
    let id = UUID()
    let file: ImportFile
    let guess: LayoutGuess
    /// The engine's readings, best first; empty: the column check at once.
    var readings: [FileReading] = []
    var attempt: ImportAttempt? = nil
}

@MainActor
protocol ImportBackgroundActivity {
    func begin(expiration: @escaping @MainActor () -> Void)
    func end()
}

@MainActor
final class ApplicationImportActivity: ImportBackgroundActivity {
    private var identifier: UIBackgroundTaskIdentifier = .invalid
    func begin(expiration: @escaping @MainActor () -> Void) {
        identifier = UIApplication.shared.beginBackgroundTask(withName: "Import bank files") { [weak self] in
            MainActor.assumeIsolated { expiration(); self?.end() }
        }
    }
    func end() {
        guard identifier != .invalid else { return }
        UIApplication.shared.endBackgroundTask(identifier)
        identifier = .invalid
    }
}

@MainActor @Observable
final class ImportStore {
    /// Tests control the banner's time independently of engine/dashboard work.
    typealias BannerScheduler = @MainActor (Duration, @escaping @MainActor () -> Void) -> Task<Void, Never>
    static func scheduleBanner(after delay: Duration, action: @escaping @MainActor () -> Void) -> Task<Void, Never> {
        Task {
            do { try await Task.sleep(for: delay) } catch { return }
            action()
        }
    }
    private let bannerScheduler: BannerScheduler
    private let batchSleep: @MainActor () async throws -> Void
    private(set) var banner: ImportBanner?
    private(set) var isImporting = false
    private var readingCount = 0
    private var readingGeneration = 0
    private var pending: [ImportAttempt] = []
    private var pendingPDFs: [String] = []
    /// Files received before the store opens wait unread, including shared copies in the Inbox.
    private var unread: [(urls: [URL], source: ImportFileSource)] = []
    private var attempted: [ImportAttempt] = []
    private var batchScheduled = false
    @ObservationIgnored private var batchTask: Task<Void, Never>?
    @ObservationIgnored private var bannerTask: Task<Void, Never>?
    @ObservationIgnored private var uploadTask: Task<Void, Never>?
    /// Files whose layout the person confirms first, one sheet at a time .
    private(set) var layoutQueue: [LayoutRequest] = []
    /// An import that added payments ended while no category is chosen, so the category picker shows over
    /// the app (ContentView), saying they are in; ticking sorts them at once. Decided here, at the import's end, for
    /// every way files come in (`finishIfDone`).
    private(set) var asksForCategories = false
    /// Brief 99: an import ended that added payments. While payments are Not sorted, the quick sort is
    /// offered in the result's place once the result, the category picker and every other window are done
    /// (`QuickSortOffer`); answered (Go through, Later, a swipe down, or the flow opened from Not sorted's list) or over
    /// when nothing is left Not sorted.
    private(set) var offersQuickSort = false
    /// Payments the import under way has added so far: all its files, those confirmed in the file check window too.
    @ObservationIgnored private var addedSoFar = 0
    private var generation = 0
    private var uploadID: UUID?
    private let dashboard: DashboardStore
    private let background: any ImportBackgroundActivity
    /// Where a confirmed unknown bank's format goes when the person sends it ; nil: never offered.
    private let outbox: BankOutbox?

    private(set) var wantsPaymentReview = false
    var paymentsToCheck: Int { phone?.summary.paymentsToCheck ?? 0 }

    func reviewPayments() { wantsPaymentReview = paymentsToCheck > 0 }
    func closePaymentReview() { wantsPaymentReview = false }

    var isBusy: Bool { readingCount > 0 || isImporting || batchScheduled || !unread.isEmpty }
    var waitingCount: Int { pending.count + attempted.count }
    var canRetry: Bool { !attempted.isEmpty && !isImporting && (phone != nil || dashboard.isSample) }
    /// A swipe down on the result does what its Dismiss does, or the send card's Not now (both `close()`), brief 41.
    /// Not while Retry and Discard are offered: a swipe would put the files aside without a choice. Not while the
    /// format is being sent, when Not now waits too.
    var closesBySwipe: Bool {
        guard let banner, !canRetry else { return false }
        return banner.share?.shown != .sending
    }
    var layoutRequest: LayoutRequest? { layoutQueue.first }

    init(dashboard: DashboardStore, background: any ImportBackgroundActivity = ApplicationImportActivity(),
         outbox: BankOutbox? = nil, bannerScheduler: @escaping BannerScheduler = ImportStore.scheduleBanner,
         batchSleep: @escaping @MainActor () async throws -> Void = { try await Task.sleep(for: .milliseconds(250)) }) {
        self.bannerScheduler = bannerScheduler
        self.batchSleep = batchSleep
        self.dashboard = dashboard
        self.background = background
        self.outbox = outbox
    }

    private var phone: PhoneBackend? { dashboard.phone }

    func showSampleUnavailable() { show("Not available with sample data", success: false) }

    func showReceiptResult(_ line: String) {
        show(line, success: true)
        UIAccessibility.post(notification: .announcement, argument: line)
    }

    func show(_ message: String, success: Bool, files: [String] = [], share: BankFormatCard? = nil,
              results: [PhoneImportResult] = [], pdfNames: [String] = []) {
        bannerTask?.cancel()
        let banner = ImportBanner(notice: message, success: success, noticeFiles: files, pdfNames: pdfNames,
                                  share: share, results: results)
        self.banner = banner
        // With the send card the result waits for an answer; once answered it goes after the same pause. (Only the id
        // is captured: the banner holds the card, so capturing it would keep both alive.)
        let id = banner.id
        share?.onAnswered = { [weak self] in self?.dismissLater(id) }
        guard success, share == nil, pdfNames.isEmpty else { return }
        dismissLater(id)
    }

    private func dismissLater(_ id: UUID) {
        guard banner?.pdfNames.isEmpty == true else { return }
        bannerTask?.cancel()
        bannerTask = bannerScheduler(.milliseconds(4500)) { [weak self] in
            if self?.banner?.id == id { self?.banner = nil }
        }
    }

    func dismiss() { bannerTask?.cancel(); banner = nil }

    /// The person closes the result: a send card not answered yet counts as "Not now" (never asked again for that
    /// layout).
    func close() {
        banner?.share?.notNow()
        dismiss()
    }

    func discard() {
        stopWork()
        readingGeneration += 1
        readingCount = 0
        pending.removeAll()
        pendingPDFs.removeAll()
        attempted.removeAll()
        unread.removeAll()
        layoutQueue.removeAll()
        dismiss()
        finishIfDone()
    }

    private func stopWork() {
        generation += 1
        uploadTask?.cancel()
        uploadTask = nil
        uploadID = nil
        background.end()
        isImporting = false
        batchTask?.cancel()
        batchTask = nil
        batchScheduled = false
    }

    func storeDeletionStarted() {
        if isImporting {
            // If deletion fails, a new backend reads these files again. Already saved rows deduplicate as usual.
            pending.insert(contentsOf: attempted, at: 0)
            attempted.removeAll()
        }
        stopWork()
    }

    func storeDeleted() {
        addedSoFar = 0
        asksForCategories = false
        offersQuickSort = false
        discard()
    }

    func receive(_ urls: [URL], source: ImportFileSource = .picker) async {
        guard !urls.isEmpty else { return }
        guard !dashboard.isSample else { showSampleUnavailable(); return }
        guard phone != nil else {
            unread.append((urls, source))
            return
        }
        let generation = readingGeneration
        // Classify PDFs by URL before reading, even if a provider has not downloaded the document.
        let pdfs = urls.filter(\.isPDFImport)
        let bankURLs = urls.filter { !$0.isPDFImport }
        pendingPDFs.append(contentsOf: pdfs.map(\.lastPathComponent))
        readingCount += 1
        defer {
            if generation == readingGeneration {
                if source == .shared { ImportFileReader.removeSharedCopies(urls) }
                readingCount -= 1
                schedulePendingImport()
                finishIfDone()
            }
        }
        do {
            // Capture the bytes off main. Shared copies are removed only while this reading is current.
            guard !bankURLs.isEmpty else { return }
            let files = try await Task.detached { try ImportFileReader.read(bankURLs) }.value
            guard generation == readingGeneration else { return }
            pending.append(contentsOf: files.map { ImportAttempt(file: $0) })
        } catch {
            guard generation == readingGeneration, phone != nil else { return }
            show(error.localizedDescription, success: false, pdfNames: takePendingPDFs())
        }
    }

    func storeOpened() async {
        let generation = generation
        while generation == self.generation, phone != nil, !unread.isEmpty {
            let files = unread.removeFirst()
            await receive(files.urls, source: files.source)
        }
        guard generation == self.generation else { return }
        await importPendingFiles()
    }

    func importPendingFiles() async {
        batchTask?.cancel()
        batchTask = nil
        batchScheduled = false
        guard !isImporting, readingCount == 0, let phone else { return }
        if attempted.isEmpty { attempted = pending; pending.removeAll() }
        guard !attempted.isEmpty else { return }
        isImporting = true
        let id = UUID()
        uploadID = id
        let generation = generation
        let task = Task {
            await self.importBatch(using: phone, generation: generation)
            guard self.uploadID == id else { return }
            self.background.end()
            self.uploadTask = nil
            self.uploadID = nil
            self.isImporting = false
            self.schedulePendingImport()
            self.finishIfDone()
        }
        uploadTask = task
        background.begin { [weak self] in self?.uploadTask?.cancel() }
        await task.value
    }

    /// Waits for automatic batching and its upload/reload to finish without starting another import (tests).
    func pendingImportsFinished() async {
        while batchTask != nil || uploadTask != nil {
            await batchTask?.value
            await uploadTask?.value
        }
    }

    private func importBatch(using phone: PhoneBackend, generation: Int) async {
        let current = { generation == self.generation && phone === self.phone }
        do {
            try Task.checkCancellation()
            let results = try await phone.importFiles(attempts: attempted)
            guard current() else { return }
            try Task.checkCancellation()
            await dashboard.messages?.importFinished(results, ledger: phone.ledger)
            guard current() else { return }
            addedSoFar += results.reduce(0) { $0 + $1.added }
            if results.contains(where: { $0.marked > 0 }) { reviewPayments() }
            // Failed files remain for Retry. Unknown layouts are confirmed separately.
            attempted = zip(attempted, results).compactMap { file, result in
                if result.failed && !result.deleted { return file }
                if let guess = result.layoutGuess {
                    layoutQueue.append(LayoutRequest(file: file.file, guess: guess, readings: result.readings, attempt: file))
                }
                return nil
            }
            show("", success: attempted.isEmpty && !results.contains { $0.failed },
                 share: outbox?.card(for: results.compactMap(\.bankFormat)), results: results,
                 pdfNames: takePendingPDFs())
            await dashboard.reloadAfterImport()
        } catch {
            guard current() else { return }
            let message = error is CancellationError
                ? String(localized: "Import interrupted. Retry when you return to Aresium.") : error.localizedDescription
            show(message, success: false, files: attempted.map { "\($0.file.name): \(message)" },
                 pdfNames: takePendingPDFs())
        }
    }

    /// The person confirmed a file's layout (it is saved): the file is read again with it.
    func layoutConfirmed(_ request: LayoutRequest) {
        guard let index = layoutQueue.firstIndex(where: { $0.id == request.id }) else { return }
        layoutQueue.remove(at: index)
        // The confirmed bank file still belongs to the result that listed these PDFs.
        if pending.isEmpty { pendingPDFs.append(contentsOf: banner?.pdfNames ?? []) }
        pending.append(request.attempt ?? ImportAttempt(file: request.file))
        schedulePendingImport()
    }

    /// The person did not confirm a layout: the file is not imported.
    func layoutSkipped(_ request: LayoutRequest) {
        layoutQueue.removeAll { $0.id == request.id }
        finishIfDone()
    }

    private func takePendingPDFs() -> [String] {
        let names = pendingPDFs
        pendingPDFs.removeAll()
        return names
    }

    // MARK: the category picker after an import

    /// An import is done when nothing is read, waiting, imported or checked in the file check window any more (files
    /// that failed and wait for Retry do not hold it: Retry is an import of its own). When it added payments while no
    /// category is chosen , the category picker opens: once per import, whether the files came from the
    /// picker, the share sheet or the file check window. Not after a cancelled picker, a failed file, a file whose
    /// payments were all there already, or with categories chosen; a restore from an export and the tour do not import
    /// through here.
    private func finishIfDone() {
        guard !isBusy else { return }
        if !pendingPDFs.isEmpty {
            let names = takePendingPDFs()
            if canRetry, banner != nil {
                banner?.pdfNames.append(contentsOf: names)
            } else {
                show("", success: false, pdfNames: names)
            }
        }
        guard pending.isEmpty, layoutQueue.isEmpty else { return }
        let added = addedSoFar
        addedSoFar = 0
        guard added > 0 else { return }
        offersQuickSort = true
        guard phone?.waitsForCategories == true else { return }
        bannerTask?.cancel()            // the result waits under the picker; it is counted again when the picker closes
        asksForCategories = true
    }

    /// The quick sort's offer answered, or over (brief 99): it shows again only after the next import that adds payments.
    func quickSortOfferAnswered() { offersQuickSort = false }

    /// The category picker after an import closed (Done, or swiped away; closing with nothing ticked is allowed: the
    /// payments stay Not sorted and the next import asks again). The result line is counted again as the store holds
    /// it now, so it never claims numbers the picker changed, then goes after the usual pause.
    @discardableResult
    func categoriesClosed() -> Task<Void, Never>? {
        guard asksForCategories else { return nil }
        asksForCategories = false
        return Task { await recountBanner() }
    }

    private func recountBanner() async {
        guard let shown = banner, !shown.results.isEmpty, let phone else { return }
        do {
            let results = try await phone.recount(shown.results)
            guard banner?.id == shown.id else { return }        // a newer result is showing
            banner?.results = results
        } catch {
            // The numbers could not be read again: the line goes rather than claim old ones.
            if banner?.id == shown.id { dismiss() }
            return
        }
        if shown.success, shown.share == nil { dismissLater(shown.id) }
    }

    private func schedulePendingImport() {
        guard attempted.isEmpty, !pending.isEmpty, readingCount == 0, !isImporting, phone != nil else { return }
        batchTask?.cancel()
        batchScheduled = true
        batchTask = Task { [weak self, batchSleep] in
            do { try await batchSleep() } catch { return }
            guard !Task.isCancelled else { return }
            guard let self else { return }
            self.batchTask = nil
            await self.importPendingFiles()
        }
    }
    #if DEBUG
    /// `-sampleLayout`: imports made-up files as if they were picked.
    func debugImport(_ files: [ImportFile]) {
        pending.append(contentsOf: files.map { ImportAttempt(file: $0) })
        schedulePendingImport()
    }
    /// `-sampleQuickSortOffer` in the phone sample: as after an import, the quick sort offers what is Not sorted.
    func debugOfferQuickSort() { offersQuickSort = true }
    /// `-sampleImportResult` in the phone sample: an import's result that stays (no timer), for screenshots.
    func debugShowResult(_ results: [PhoneImportResult]) {
        bannerTask?.cancel()
        banner = ImportBanner(success: true, results: results)
    }
    func seedDebugImportFailure() {
        attempted = [ImportAttempt(file: ImportFile(name: "bank.csv", data: Data("fictional".utf8)))]
        show("Import failed", success: false, files: ["bank.csv: Unknown format"])
    }
    #endif

}

private extension URL {
    nonisolated var isPDFImport: Bool { isFileURL && pathExtension.lowercased() == "pdf" }
}
