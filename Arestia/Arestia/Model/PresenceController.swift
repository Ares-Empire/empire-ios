import Foundation
import Observation
import os

struct PresenceHistory {
    let key: String

    func restore(enrolledAt: Date?) -> PresenceMachine {
        let stop = UserDefaults.standard.string(forKey: key + ".stop").flatMap(PresenceStop.init(rawValue:))
        let failures = UserDefaults.standard.integer(forKey: key + ".failures")
        return PresenceMachine(enrolledAt: enrolledAt, stopped: stop, failures: failures)
    }

    func save(_ progress: PresenceMachine.Progress) {
        UserDefaults.standard.set(progress.failures, forKey: key + ".failures")
        UserDefaults.standard.set(progress.stopped?.rawValue, forKey: key + ".stop")
    }
}

protocol PresenceLink: AnyObject {
    func send(_ event: PresenceMachine.Event)
    func close()
}

extension PresenceRadio: PresenceLink {}

/// Owned by the application delegate. Only the foreground UI supplies a home client. Radio
/// restoration and signing do not depend on creating a scene, the event stream or a network.
@MainActor @Observable
final class PresenceController {
    private let connection: FlatdConnection
    private let vaultFor: (UUID) -> PresenceVault
    private let makePicker: () -> (any PresenceAccessories)?
    private let authenticate: () async -> OwnerCheck
    private weak var store: FlatStore?
    private var pairingID: UUID?
    private var pin: FlatdPin?
    private var vault: PresenceVault?
    private var record: PresenceRecord?
    var radio: (any PresenceLink)?
    private var picker: (any PresenceAccessories)?
    private var session = UUID()
    private var link = UUID()
    private var reading: Task<Void, Never>?
    private var checkingUnknownKey = false
    private var foreground = OSAllocatedUnfairLock(initialState: false)
    private var active = false
    private var forgetting = false
    private var pendingUnknownCheck = false
    private var wantsPairing = false
    private var home: PresenceLine?
    private var local: PresenceLine = .connecting
    private(set) var busy = false
    private(set) var extraBoards = false

    #if DEBUG && targetEnvironment(simulator)
    private var fake: FakePresence?
    #endif

    init(connection: FlatdConnection = .live, vault: @escaping (UUID) -> PresenceVault = PresenceVault.live,
         makePicker: @escaping () -> (any PresenceAccessories)? = { PresencePicker() },
         authenticate: @escaping () async -> OwnerCheck = {
             await AlarmAuthentication.confirmOwner(reason: String(localized: "Set up recognition for this iPhone."))
         }) {
        self.connection = connection
        vaultFor = vault
        self.makePicker = makePicker
        self.authenticate = authenticate
    }

    var row: PresenceRow {
        #if DEBUG && targetEnvironment(simulator)
        if let fake { return fake.row }
        #endif
        return PresenceRow(enrolled: record?.active != nil, accessory: record?.accessory != nil,
                           missing: record?.missing == true, route: store?.activeRoute)
    }

    var fingerprint: String? {
        #if DEBUG && targetEnvironment(simulator)
        if let fake { return [.on, .pair, .missing].contains(fake.row) ? "abcdef12" : nil }
        #endif
        return record?.active.flatMap { FlatKeyID(hex: $0.keyID)?.fingerprint }
    }

    var line: PresenceLine? {
        #if DEBUG && targetEnvironment(simulator)
        if let fake { return fake.line }
        #endif
        guard record?.active != nil else { return nil }
        if store?.activeRoute == .home, let home { return home }
        return record?.accessory == nil ? nil : local
    }

    func launch() {
        guard !forgetting, let pairing = connection.pairing else { return }
        if pairingID == pairing.id, record != nil { return }
        session = UUID()
        pairingID = pairing.id
        pin = pairing.pin
        let vault = vaultFor(pairing.id)
        self.vault = vault
        #if DEBUG && targetEnvironment(simulator)
        if let state = LaunchArguments.value("-fakePresenceLink"), state != "live",
           pairing.baseURL.host() == "127.0.0.1" {
            fake = FakePresence(state: state)
            return
        }
        #endif
        do {
            record = try vault.load(revision: pairing.revision)
            guard record?.active != nil else { return }
            startRadio()
            activatePicker(restoring: true)
        } catch {
            local = .stopped(.locked)
            presenceLog.error("presence is unavailable until first unlock")
        }
    }

    /// The caller reports route, visibility and scene changes together. Close admission even for
    /// requests still waiting for the pairing lock when the scene leaves the foreground.
    func update(store: FlatStore, active: Bool) {
        guard !forgetting else { return }
        self.store = store
        if store.pairingID != nil { launch() }
        let becameActive = active && !self.active
        self.active = active
        cancelRead()
        foreground.withLock { $0 = false }
        foreground = OSAllocatedUnfairLock(initialState: active && store.activeRoute == .home)
        home = nil
        guard active else { return }
        if becameActive {
            if radio == nil { startRadio() }
            radio?.send(.foreground)
        }
        refresh()
    }

    private func client() -> PresenceHome? {
        guard active, !forgetting, let store, store.pairingID == pairingID,
              let client = store.presenceClient(mayStart: { [foreground] in foreground.withLock { $0 } })
        else { return nil }
        #if DEBUG && targetEnvironment(simulator)
        if LaunchArguments.value("-fakePresenceLink") != nil, client.baseURL.host() != "127.0.0.1" { return nil }
        #endif
        return PresenceHome(client: client)
    }

    private func cancelRead() {
        reading?.cancel()
        reading = nil
        checkingUnknownKey = false
    }

    func refresh() {
        guard !busy, record?.active != nil || record?.candidateID != nil,
              let api = client() else { return }
        // A poll must not replace the only read allowed to restart this stop.
        guard !checkingUnknownKey else { return }
        cancelRead()
        checkingUnknownKey = pendingUnknownCheck
        pendingUnknownCheck = false
        reading = Task { [weak self, session, link, checkingUnknownKey] in
            let snapshot = try? await api.read()
            guard let self, self.session == session, !Task.isCancelled else { return }
            reading = nil
            self.checkingUnknownKey = false
            guard client() != nil else { return }
            guard let snapshot else { home = nil; return }
            apply(snapshot)
            if checkingUnknownKey, self.link == link, local == .stopped(.unknownKey),
               snapshot.keys.contains(where: { $0.id == record?.active?.keyID }) {
                radio?.send(.confirmedAtHome)
            }
        }
    }

    private func apply(_ snapshot: PresenceHome.Snapshot) {
        guard var record, let vault, let pin else { return }
        if let id = record.candidateID, snapshot.keys.contains(where: { $0.id == id }) {
            do {
                try vault.confirm(&record, id: id, flatd: snapshot.flatd_spki, pin: pin)
                installed(record)
            } catch { presenceLog.error("could not restore the pending enrolment") }
        }
        guard let id = record.active?.keyID else { return }
        home = snapshot.status(for: id)
        let missing = home == .missing
        if missing != record.missing {
            record.missing = missing
            self.record = record
            try? vault.save(record)
        }
    }

    private func ownerCheck() async -> OwnerCheck {
        #if DEBUG && targetEnvironment(simulator)
        if LaunchArguments.value("-fakePresenceLink") == "live", client()?.client.baseURL.host() == "127.0.0.1" {
            return .confirmed
        }
        #endif
        return await authenticate()
    }

    func setup(code: String) async -> AlarmTurnOffSetup? {
        guard !busy, !forgetting, let vault, let pin, let sessionStore = store else { return .failed }
        guard code.count == 8, AlarmTurnOffSetup.code(code) == code else { return .wrongCode }
        guard client() != nil else { return .homeRequired }
        busy = true
        cancelRead()
        let current = session
        defer {
            if session == current {
                busy = false
                if pendingUnknownCheck { refresh() }
            }
        }
        radio?.send(.setup)
        let check = await ownerCheck()
        guard check == .confirmed else { return check == .cancelled ? .cancelled : .failed }
        // Face ID can return just before the scene becomes active again. No HTTP while inactive.
        for _ in 0..<20 where !active && current == session && !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(100))
        }
        guard current == session, !Task.isCancelled, sessionStore === store, let api = client(),
              var pending = record else { return .homeRequired }
        do {
            let spki = try vault.candidate(&pending)
            record = pending
            let confirmation = try await api.enrol(code: code, spki: spki, signer: vault.key(pending.candidateSlot))
            guard current == session, !Task.isCancelled, sessionStore === store, client() != nil,
                  var latest = record else { return .homeRequired }
            try vault.confirm(&latest, id: FlatKeyID(spki: spki).hex, flatd: confirmation.spki,
                              pin: pin, enrolledAt: confirmation.enrolledAt)
            installed(latest)
            if latest.accessory == nil { pair() }
            return nil
        } catch PresenceHome.Failure.wrongCode { return .wrongCode }
        catch PresenceHome.Failure.homeRequired { return .homeRequired }
        catch { return .failed }
    }

    private func installed(_ confirmed: PresenceRecord) {
        clearHistory()
        record = confirmed
        home = nil
        startRadio()
        activatePicker()
    }

    private func activatePicker(restoring: Bool = false) {
        guard picker == nil, record?.active != nil else { return }
        #if DEBUG && targetEnvironment(simulator)
        if LaunchArguments.value("-fakePresenceLink") != nil { return }
        #endif
        picker = makePicker()
        var firstReport = true
        picker?.activate { [weak self, pairingID] authorized, added in
            guard let self, self.pairingID == pairingID, !forgetting, var record, let vault, let picker else { return }
            let pending = ForgottenBoards.ids
            let remaining = pending.intersection(picker.boardIDs)
            if pending != remaining { ForgottenBoards.ids = remaining }
            if firstReport, !remaining.isEmpty { picker.retryRemoval(remaining) }
            let ids = authorized.subtracting(remaining)
            // Recover a choice completed just before process death. Never silently adopt a board
            // left over from a previous flat, or the last of several after the selected one goes.
            defer { firstReport = false }
            let choice = wantsPairing ? added : nil
            let reconcile = record.accessory != nil || (firstReport && restoring && !record.requiresChoice) || choice != nil
            let selected = reconcile ? Self.selection(saved: record.accessory, ids: ids, added: choice) : nil
            let requiresChoice = selected == nil && (record.accessory != nil || record.requiresChoice || !ids.isEmpty)
            if selected != nil { wantsPairing = false }
            extraBoards = selected != nil && ids.count > 1
            guard record.accessory != selected || record.requiresChoice != requiresChoice else { return }
            record.accessory = selected
            record.requiresChoice = requiresChoice
            do { try vault.save(record) }
            catch {
                presenceLog.error("could not save the selected presence board")
                record.accessory = nil
            }
            self.record = record
            clearHistory()
            startRadio()
        }
    }

    static func selection(saved: UUID?, ids: Set<UUID>, added: UUID?) -> UUID? {
        if let saved { return ids.contains(saved) ? saved : nil }
        if let added, ids.contains(added) { return added }
        return ids.count == 1 ? ids.first : nil
    }

    func pair() {
        wantsPairing = true
        picker?.pick()
    }
    func removeExtraBoards() {
        if let id = record?.accessory { picker?.remove(except: id) }
    }

    private func stopRadio() {
        pendingUnknownCheck = false
        link = UUID()
        radio?.close()
        radio = nil
    }

    private func startRadio() {
        stopRadio()
        guard let record, let enrolled = record.active, let board = record.accessory,
              !ForgottenBoards.ids.contains(board), let pin, let vault, let id = FlatKeyID(hex: enrolled.keyID),
              let wire = try? PresenceProtocol(spki: enrolled.flatdSPKI, pin: pin) else { return }
        let key = vault.key(enrolled.slot)
        guard let spki = try? key.publicKey(), FlatKeyID(spki: spki) == id else {
            local = .stopped(.locked)
            presenceLog.notice("stop: presence key unavailable")
            return
        }
        guard let defaultsKey else { return }
        let history = PresenceHistory(key: defaultsKey)
        let machine = history.restore(enrolledAt: enrolled.enrolledAt)
        local = machine.stopped.map(PresenceLine.stopped) ?? lastVerification ?? .connecting
        #if targetEnvironment(simulator)
        return
        #else
        radio = PresenceRadio(id: board, signer: key, keyID: id, wire: wire,
                              machine: machine) { [weak self, link] update in
            DispatchQueue.main.async {
                guard let self, self.link == link else { return }
                switch update {
                case let .progress(progress): history.save(progress)
                case let .line(line): self.received(line)
                }
            }
        }
        #endif
    }

    private var defaultsKey: String? { pairingID.map { "Presence.\($0)" } }
    private var lastVerification: PresenceLine? {
        guard let defaultsKey, let date = UserDefaults.standard.object(forKey: defaultsKey + ".verified") as? Date
        else { return nil }
        return .verified(date)
    }

    private func clearHistory() {
        guard let defaultsKey else { return }
        local = .connecting
        UserDefaults.standard.removeObject(forKey: defaultsKey + ".failures")
        UserDefaults.standard.removeObject(forKey: defaultsKey + ".stop")
        UserDefaults.standard.removeObject(forKey: defaultsKey + ".verified")
    }

    func received(_ update: PresenceLine) {
        guard let defaultsKey, !forgetting else { return }
        local = update
        pendingUnknownCheck = update == .stopped(.unknownKey)
        let defaults = UserDefaults.standard
        switch update {
        case let .verified(date):
            defaults.set(date, forKey: defaultsKey + ".verified")
            refresh()
        case .stopped:
            if pendingUnknownCheck {
                cancelRead()
                refresh()
            }
        case .connecting:
            local = lastVerification ?? .connecting
        default: break
        }
    }

    func beginForget(pairing: UUID?) -> PresenceRemoval? {
        guard let pairing, pairing == pairingID else { return nil }
        forgetting = true
        session = UUID()
        foreground.withLock { $0 = false }
        cancelRead()
        var boards = picker?.boardIDs ?? []
        if let saved = record?.accessory { boards.insert(saved) }
        stopRadio()
        record = nil
        home = nil
        busy = false
        return vault.map { PresenceRemoval(pairing: pairing, vault: $0, boards: boards) }
    }

    func endForget(success: Bool) {
        guard forgetting else { return }
        forgetting = false
        if success {
            clearHistory()
            picker?.remove(except: nil)
            picker = nil
            extraBoards = false
            wantsPairing = false
            vault = nil
            pin = nil
            pairingID = nil
            #if DEBUG && targetEnvironment(simulator)
            fake = nil
            #endif
        } else {
            launch()
            if let store { update(store: store, active: active) }
        }
    }
}
