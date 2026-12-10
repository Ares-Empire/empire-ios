import Foundation
import Observation

/// Settings and offer API for brief 46. Only the live app installs this model; tests inject their own center/defaults.
@MainActor @Observable
final class AresiumMessages {
    static let preferencesKey = "aresium.messages.preferences"
    static let historyKey = "aresium.messages.history"
    static let progressKey = "aresium.messages.progress"
    /// Survives the in-app language restart, including its serial queue.
    static let live = AresiumMessages(defaults: .standard, center: LocalMessageCenter())

    private(set) var preferences: MessagePreferences
    private(set) var authorization = MessageAuthorization.notAsked
    private(set) var error: String?
    /// The dashboard observes only eligibility, not the page's individual preferences or scheduling context.
    private(set) var shouldOfferReminder = false
    /// The import that readied the offer came in this opening of the app, so the offer waits until Aresium is opened
    /// again: a launch, or coming back from the background (`appOpenedAgain`). Brief 215, the first-run review's
    /// finding 11: right after the first import a newcomer met the result, the quick sort's offer and then this one, so
    /// the first minute now asks two things at most (the category list and the quick sort). Another import in the same
    /// opening does not end the wait (a file confirmed in the file check window is an import of its own).
    private(set) var offerWaitsForNextOpening = false
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let scheduler: MessageScheduler
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private var history: MessageHistory
    @ObservationIgnored private var context = MessageContext()
    @ObservationIgnored private var dashboard: Dashboard?
    @ObservationIgnored private var ledger: PhoneLedger?
    @ObservationIgnored private var queue: Task<Void, Never>?
    @ObservationIgnored private let dataGeneration = StoreWorkGeneration()
    @ObservationIgnored private let reviewGeneration = StoreWorkGeneration()
    @ObservationIgnored private var deleting = false

    init(defaults: UserDefaults, center: any MessageNotificationCenter,
         now: @escaping @Sendable () -> Date = Date.init,
         calendar: @escaping @Sendable () -> Calendar = { Calendar.current }) {
        self.defaults = defaults
        self.now = now
        let progress = defaults.data(forKey: Self.progressKey)
            .flatMap { try? JSONDecoder().decode(MessageProgress.self, from: $0) } ?? MessageProgress()
        scheduler = MessageScheduler(center: center, now: now, calendar: calendar, progress: progress)
        preferences = defaults.data(forKey: Self.preferencesKey)
            .flatMap { try? JSONDecoder().decode(MessagePreferences.self, from: $0) } ?? MessagePreferences()
        history = defaults.data(forKey: Self.historyKey)
            .flatMap { try? JSONDecoder().decode(MessageHistory.self, from: $0) } ?? MessageHistory()
    }

    /// Save a page's choice and reschedule. Turning the master switch on requests alert + sound once, if not asked.
    func setPreferences(_ value: MessagePreferences) {
        guard !deleting else { return }
        var value = value
        value.hour = min(23, max(0, value.hour))
        value.minute = min(59, max(0, value.minute))
        let asks = value.enabled && !preferences.enabled
        if value.enabled && value.importReminder && history.reminderStarted == nil {
            history.reminderStarted = now()
        }
        preferences = value
        updateOffer()
        save()
        enqueue(askPermission: asks)
    }

    func setEnabled(_ enabled: Bool) {
        var value = preferences
        value.enabled = enabled
        setPreferences(value)
    }

    /// Called for every successful import's account, also one with no new rows (`PhoneImportResult.accountID`).
    /// Every successful file read moves the reminder. The one-time offer still requires new payments.
    func recordImport(accounts: Set<String>, addedPayments: Int, at date: Date? = nil) {
        guard !deleting, context.permitsMessages else { return }
        let date = date ?? now()
        for account in accounts { history.accountImports[account] = date }
        if !accounts.isEmpty || addedPayments > 0 { history.lastImport = date }
        if addedPayments > 0 {
            if !history.offered && !preferences.enabled && !history.offerReady {
                history.offerReady = true
                offerWaitsForNextOpening = true
            }
        }
        updateOffer()
        save()
        enqueue()
    }

    /// Aresium was opened again (back from the background; a launch makes a new model): an offer readied before may
    /// show now.
    func appOpenedAgain() {
        if offerWaitsForNextOpening { offerWaitsForNextOpening = false }
    }

    /// The offer's answer (including Not now) consumes it permanently, regardless of the chosen switches.
    func finishReminderOffer() {
        guard !deleting else { return }
        history.offered = true
        history.offerReady = false
        updateOffer()
        save()
    }

    func setContext(_ value: MessageContext) {
        let hidesDelivered = value.locked && !context.locked
        context = value
        updateOffer()
        enqueue(clearDelivered: hidesDelivered)
    }

    func setStore(_ ledger: PhoneLedger?) {
        reviewGeneration.advance()
        context.storeOpen = ledger != nil
        updateOffer()
        self.ledger = ledger
        dashboard = nil
        enqueue(askPermission: preferences.enabled)
    }

    func setTour(_ tour: Bool) { context.tour = tour; updateOffer(); enqueue() }
    func setLocked(_ locked: Bool) {
        let changed = locked != context.locked
        context.locked = locked
        enqueue(clearDelivered: locked && changed)
    }

    /// Every dashboard build and foreground/launch; a language restart uses the same model and the new language.
    func dashboardBuilt(_ dashboard: Dashboard?) {
        reviewGeneration.advance()
        self.dashboard = dashboard
        refresh()
    }

    func refresh() { context.language = .current; enqueue() }

    func beginDeletion() {
        deleting = true
        dataGeneration.advance()
    }

    func resumeAfterDeletion() { deleting = false }

    /// The holder calls this after draining the old scheduler and removing the store's files.
    func deleteAll() async {
        let wasDeleting = deleting
        if !wasDeleting { beginDeletion() }
        defer { if !wasDeleting { resumeAfterDeletion() } }
        await idle()
        preferences = MessagePreferences()
        history = MessageHistory()
        offerWaitsForNextOpening = false
        updateOffer()
        dashboard = nil
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("aresium.messages.") {
            defaults.removeObject(forKey: key)
        }
        do {
            let result = try await scheduler.update(preferences: preferences, history: history, context: context,
                                                    dashboard: nil, ledger: nil, askPermission: false,
                                                    clearDelivered: true, resetProgress: true)
            authorization = result.authorization
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    func importFinished(_ files: [PhoneImportResult], ledger: PhoneLedger) async {
        guard !deleting, context.permitsMessages, ledger === self.ledger else { return }
        let generation = dataGeneration.current
        let reads = files.filter { !$0.replayedAttempt }
        let ids = Set(reads.flatMap(\.newIDs))
        do {
            // Every file read into an account counts as an import of it, also one that brought nothing new.
            let accounts = try await ledger.messageAccountsForNewPayments(ids)
                .union(reads.filter { $0.error == nil }.compactMap(\.accountID))
            guard generation == dataGeneration.current else { return }
            recordImport(accounts: accounts, addedPayments: reads.reduce(0) { $0 + $1.added })
        } catch {
            if generation == dataGeneration.current { self.error = error.ledgerFailureMessage }
        }
    }

    /// Wait for queued scheduling (tests, and a destructive reset).
    func idle() async { await queue?.value }

    private func save() {
        defaults.set(try? JSONEncoder().encode(preferences), forKey: Self.preferencesKey)
        defaults.set(try? JSONEncoder().encode(history), forKey: Self.historyKey)
    }

    private func updateOffer() {
        let value = !deleting && context.permitsMessages && !preferences.enabled && history.offerReady && !history.offered
        if shouldOfferReminder != value { shouldOfferReminder = value }
    }

    private func enqueue(askPermission: Bool = false, clearDelivered: Bool = false) {
        guard !deleting else { return }
        let generation = dataGeneration.current
        let isCurrent: @Sendable () -> Bool = { [dataGeneration] in dataGeneration.current == generation }
        let previous = queue
        let preferences = preferences, history = history, context = context, dashboard = dashboard, ledger = ledger
        let reviewRevision = reviewGeneration.current
        queue = Task {
            await previous?.value
            guard isCurrent() else { return }
            do {
                let observer = await ledger?.batchObserver()
                let revision = dashboard?.ledgerRevision
                let currentReview: @Sendable () -> Bool = { [reviewGeneration] in
                    isCurrent() && reviewGeneration.current == reviewRevision
                        && (revision.map { observer?.token == $0 } ?? true)
                }
                let committed = currentReview() ? dashboard : nil
                let result = try await scheduler.update(preferences: preferences, history: history, context: context,
                                                            dashboard: committed, ledger: committed == nil ? nil : ledger,
                                                            askPermission: askPermission, clearDelivered: clearDelivered,
                                                            isCurrent: isCurrent, isReviewCurrent: currentReview)
                guard isCurrent() else { return }
                if authorization != result.authorization { authorization = result.authorization }
                if result.progress == MessageProgress() { defaults.removeObject(forKey: Self.progressKey) }
                else { defaults.set(try? JSONEncoder().encode(result.progress), forKey: Self.progressKey) }
                if error != nil { error = nil }
            } catch {
                guard isCurrent() else { return }
                self.error = error.ledgerFailureMessage
            }
            #if DEBUG
            if LaunchArguments.current.contains("-logMessages") { await scheduler.logPending() }
            #endif
        }
    }
}
