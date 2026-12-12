import Foundation
import Network
import notify
import Observation
import os

/// Route selection also allows a wired path. Reconnection tracks Wi-Fi itself.
nonisolated struct FlatNetworkPath: Sendable {
    let wifi: Bool
    var wired = false

    var routePath: HomeRoute.Path { wifi || wired ? .localPossible : .remoteOnly }

    static func updates() -> AsyncStream<Self> {
        let monitor = NWPathMonitor()
        return AsyncStream { continuation in
            monitor.pathUpdateHandler = { path in
                continuation.yield(Self(wifi: path.usesInterfaceType(.wifi),
                                        wired: path.usesInterfaceType(.wiredEthernet)))
            }
            continuation.onTermination = { _ in
                monitor.pathUpdateHandler = nil
                monitor.cancel()
            }
            monitor.start(queue: .global(qos: .userInitiated))
        }
    }
}

/// The flat as the app shows it: flatd's devices, modes and scenes, kept live by its event stream, and every command
/// the screens send. One store for the home screen and the 3D tab, so both show the same state.
///
/// - Live: the stream's snapshot replaces everything, then each state or mode event is merged in (whoever made the
///   change: this app, Claude, a wall button, a timer). The stream reconnects by itself, quietly, with growing pauses;
///   when the Mac's address changed it finds flatd again over Bonjour.
/// - Commands go over HTTPS; flatd answers once the device confirmed, and that answer is shown at once (the stream
///   brings the same a moment later). Nothing is shown as done before flatd said so: a blind's position while a finger
///   drags it is the finger's, and once let go it shows as asked for ("Sending") until flatd answers.
/// - Not reachable (the Mac asleep, away from home): the last state stays on screen, marked as not live; no alerts.
/// - The key and every request go only to a server that proved flatd's key (`FlatdPin`, checked by the transport on
///   every connection); Bonjour and the saved address only say where to look.
///
/// **One pairing for its whole life** (one flat per install, docs/ARESTIA-APP.md): a store is made for the saved
/// pairing (`pairingID`), or for none (the connect screen), and never changes flat. Forget and a first pairing make a
/// new one (`FlatSession`); the old store is retired (`retire`): its loop and every command are cancelled, its
/// listeners dropped, and whatever of it is still on its way finds it retired and changes nothing. A fresh code of the
/// same flat only renews key and address (`connect`).
///
/// One loop follows flatd at a time: each has its own generation, and after every wait it checks it is still the
/// store's loop before it changes anything.
@MainActor @Observable
final class FlatStore {
    enum Link: Equatable {
        /// No pairing: the connect screen.
        case notSetUp
        /// Asking flatd (first time this launch, back from the background, or after the stream dropped: then the
        /// screens say "Reconnecting" over the last state).
        case connecting
        case live
        /// flatd does not answer.
        case offline
        /// flatd refused the key (401): the app has to pair again.
        case refused
    }

    private(set) var link: Link {
        // "Arm anyway?" holds only for what the app heard live; a dropped link (a reconnect, the background) closes it.
        didSet { if link != .live { armConfirmation = nil } }
    }
    private(set) var devices: [Device] = []
    private(set) var modes: [FlatMode] = []
    private(set) var motionLights: [MotionLight] = []
    private(set) var scenes: [FlatScene] = []
    /// flatd's alarm as the stream and the alarm's answers brought it (contract v1.11); nil: flatd has none (an older
    /// flatd, or no `[alarm]` in its config), so Home shows nothing of it. Shown as live only while the link is.
    private(set) var alarm: FlatAlarm?
    private var tappedAlarmAction: AlarmAction?
    /// A Turn on that flatd answered with what isn't watched: the alert "Arm anyway?" until the person chose, the alarm
    /// changed (an `alarm` event, a snapshot, a reply), the link dropped, or a minute passed.
    var armConfirmation: AlarmArmConfirmation?
    @ObservationIgnored private var armConfirmationExpiry: Task<Void, Never>?
    /// Turning the alarm off asks for the owner each time (the tests replace it).
    @ObservationIgnored var confirmOwner: @MainActor (String) async -> OwnerCheck = { await AlarmAuthentication.confirmOwner(reason: $0) }
    @ObservationIgnored private let turnOffSigner: (any AlarmTurnOffKey)?
    @ObservationIgnored private var turnOffKeyEpoch: UInt64 = 0
    private(set) var turnOffKeyID: TurnOffKeyID?
    private(set) var turnOffNeedsSetup = false
    private(set) var isSettingUpTurnOff = false
    /// When the stream last delivered something (for "last seen 18:40" while not live).
    private(set) var lastSeen: Date?
    /// Requests on their way, by what they change ("power:fan:…", "mode:cooking", "scene:air_out").
    private(set) var working: Set<String> = []
    /// The level requested for each light while flatd steps it there.
    private(set) var settingLevel: [String: String] = [:]
    /// A blind's position while a finger drags it.
    private(set) var dragging: [String: Int] = [:]
    /// A blind's position sent when the finger let go, until flatd answered that very request or its state confirmed
    /// that target: shown as asked for, never as done (Codex's review, rounds 5 and 6).
    private(set) var pending: [String: Int] = [:]
    /// Which request each pending position belongs to: an older request's answer never clears a newer one.
    private var pendingRequest: [String: Int] = [:]
    /// A device's new name sent to flatd, shown (quietly) until flatd confirmed it; never as done before.
    private(set) var renaming: [String: String] = [:]
    /// A thermostat's target sent, until flatd answered that very request (its state's `pending_target_c` then says
    /// the rest: on its way until the thermostat reports it).
    private(set) var sendingTarget: [String: Double] = [:]
    /// A thermostat's target flatd gave up on (its state's `pending_target_c` back to null without `target_c` reaching
    /// it): said in its row until the next change of its target. Only for the newest target this phone asked for
    /// (`targetAsked`), never for a pending target flatd cleared for another reason (Codex's fix check of PR40).
    private(set) var targetNotTaken: [String: TargetNotTaken] = [:]
    /// The newest target this phone asked each thermostat for, while flatd may still confirm it or give up on it.
    private var targetAsked: [String: Double] = [:]
    private var targetNewest: [String: Int] = [:]
    private var targetRequests = 0
    /// A movable sensor's room asked for, until flatd answered (`.some(nil)`: "not placed").
    private(set) var placing: [String: String?] = [:]
    private var moveRequests = 0
    /// Every command for one thing (a device, "mode:<id>", "scene:<id>") goes to flatd after the ones given for it
    /// before, from Home and the 3D page alike (round 7: two at once could arrive the other way round, an earlier
    /// movement after Stop; round 8: the same for two taps in 3D, a fan left on after it was tapped off): the last one
    /// given for each thing, which the next one waits for (`inLine`).
    private var lines: [String: Task<Void, Never>] = [:]
    #if DEBUG
    enum CommandPhase {
        case waiting, started
    }
    @ObservationIgnored var onCommandPhase: ((String, CommandPhase) -> Void)?
    @ObservationIgnored var beforeApplyingSnapshot: (() async -> Void)?
    var followingTask: Task<Void, Never>? { loop }
    #endif
    /// The newest command given for each blind: one still waiting when a newer one comes is not sent at all (a newer
    /// position or Stop supersedes it).
    private var blindNewest: [String: Int] = [:]
    /// Counts the times a fresh code of this flat renewed its key or address: the 3D page loads again with it, so a
    /// page fetched with the old key never reports that key's refusal.
    private(set) var credentials = 0
    /// The line at the bottom: what could not be done, or "Cooking ended · Undo".
    var offer: UndoOffer?

    /// The pairing this store is for (`FlatdPairing.id`), for its whole life; nil: none (the connect screen).
    let pairingID: UUID?
    /// That pairing's flat (its pin): a code of another flat is refused, never paired in place.
    let pin: FlatdPin?
    /// The store's part is over (Forget, a first pairing made, the app rebuilt): nothing it started or still hears
    /// changes anything.
    private(set) var isRetired = false

    let connection: FlatdConnection
    /// Nil: the real transport, which accepts only a server holding the pairing's key (the tests pass a fake).
    private let transport: FlatdTransportOverride?
    private let eventSource: FlatEventSource
    private let reach: FlatdReach
    private let paths: @Sendable () -> AsyncStream<FlatNetworkPath>
    private let homeProbeInterval: Duration
    private let loopClock: Deadline.Clock
    private let choiceClock: Deadline.Clock
    private var pathWatcher: Task<Void, Never>?
    private var networkPath: FlatNetworkPath?
    private let reloadControl: @MainActor (String) -> Void
    @ObservationIgnored private var lastControlReloads: [String: ContinuousClock.Instant] = [:]
    @ObservationIgnored private var controlReloadTasks: [String: Task<Void, Never>] = [:]
    /// Tells the session that the saved pairing is no longer this store's (a first pairing was made, or the pairing
    /// went): it builds the store anew from what is saved.
    private let pairingChanged: @MainActor () -> Void
    private var loop: Task<Void, Never>?
    /// Which loop may change the store (`run`); a stopped or replaced loop finds it changed and ends.
    private var loopGeneration = 0
    /// Commands under way, cancelled when the store retires.
    private var tasks: [UUID: Task<Void, Never>] = [:]
    /// Name cache writes preserve event order independently of the stream and its UI updates.
    private var nameWrite: Task<Void, Never>?
    /// Hears when a control or Shortcut kept a trouble (`FlatdConnection.troubleNotification`) while the app follows.
    private var troubleToken: Int32?
    struct LiveBase: Equatable {
        let address: URL
        let route: HomeRoute
        fileprivate let owner: Int
    }

    /// Only the follow call that published the address can clear it. Consumers also require a live link.
    private(set) var liveBase: LiveBase?
    var activeRoute: HomeRoute? { link == .live ? liveBase?.route : nil }

    // Publish store reads to Settings without invalidating the view from its own read.
    private var awayAccessUpdates = 0
    enum AwayAccess: Equatable {
        case unknown, ready, notSetUp
    }
    @ObservationIgnored private var lastAwayAccess = AwayAccess.unknown

    func settingsConnection() -> (pairing: FlatdPairing?, awayAccess: AwayAccess) {
        _ = awayAccessUpdates
        switch connection.saved {
        case let .paired(pairing) where pairing.id == pairingID:
            lastAwayAccess = pairing.remote == nil ? .notSetUp : .ready
            return (pairing, lastAwayAccess)
        case .unreadable:
            return (nil, lastAwayAccess)
        default:
            lastAwayAccess = .notSetUp
            return (nil, lastAwayAccess)
        }
    }

    private func learnEnrollment(_ reading: FlatdConnection.Saved, refreshSettings: Bool = false) {
        let previous = lastAwayAccess
        if case let .paired(pairing) = reading, pairing.id == pairingID {
            lastAwayAccess = pairing.remote == nil ? .notSetUp : .ready
        }
        if refreshSettings || lastAwayAccess != previous { awayAccessUpdates += 1 }
    }

    /// How often each device or mode changed in the stream, and how many snapshots came: a command's answer is shown
    /// only when nothing newer came from the stream meanwhile (Codex's review, round 2).
    private var revisions: [String: Int] = [:]
    private var snapshots = 0
    /// Who hears every change as flatd describes it (the 3D page, `FlatScreen`'s bridge).
    private var listeners: [UUID: @MainActor (FlatEvent) -> Void] = [:]
    private static let log = Logger(subsystem: "de.ares-empire.arestia", category: "store")
    /// Pauses between attempts to reach flatd again (the last one repeats).
    static let backoff: [Duration] = [.seconds(1), .seconds(2), .seconds(4), .seconds(8), .seconds(15), .seconds(30)]

    static func pause(after failures: Int) -> Duration {
        backoff[min(max(failures, 1), backoff.count) - 1]
    }

    init(pairing: FlatdPairing?, connection: FlatdConnection, transport: FlatdTransportOverride? = nil,
         eventSource: FlatEventSource = WebSocketEvents(),
         rediscover: (@Sendable () async -> [URL])? = nil,
         paths: @escaping @Sendable () -> AsyncStream<FlatNetworkPath> = FlatNetworkPath.updates,
         marker: RemoteMarker = .live, homeProbeInterval: Duration = .seconds(60),
         loopClock: Deadline.Clock = .continuous, choiceClock: Deadline.Clock = .continuous,
         allowsCellularHomeOnlyPairing: Bool = FlatdReach.isGateBuild,
         turnOffSigner: (any AlarmTurnOffKey)? = nil,
         reloadControl: @escaping @MainActor (String) -> Void = ArestiaControlKind.reload,
         pairingChanged: @escaping @MainActor () -> Void = {}) {
        self.pairingID = pairing?.id
        self.pin = pairing?.pin
        self.turnOffSigner = turnOffSigner ?? pairing.map { Self.makeTurnOffSigner(pairingID: $0.id) }
        self.connection = connection
        self.transport = transport
        self.eventSource = eventSource
        self.reach = FlatdReach(connection: connection, transport: transport, rediscover: rediscover, marker: marker,
                                allowsCellularHomeOnlyPairing: allowsCellularHomeOnlyPairing)
        self.paths = paths
        self.homeProbeInterval = homeProbeInterval
        self.loopClock = loopClock
        self.choiceClock = choiceClock
        self.reloadControl = reloadControl
        self.pairingChanged = pairingChanged
        if let pairing { lastAwayAccess = pairing.remote == nil ? .notSetUp : .ready }
        link = pairing == nil ? .notSetUp : .connecting
    }

    // MARK: what the screens read

    var fans: [Device] { devices.filter { $0.kind == .fan } }
    /// The lamps (owner, 2026-11-20) ("put the lamp under 'Lighting' in Arestia").
    var lights: [Device] { devices.filter { $0.kind == .light } }
    var rollos: [Device] { devices.filter { $0.kind == .rollo } }
    /// Plugs and other devices without a Home section. Read-only sensors linked to a light have their own card there,
    /// and the climate devices theirs (Climate, Doors).
    var others: [Device] {
        let linkedSensors = Set(motionLights.compactMap(\.sensor))
        return devices.filter { device in
            ![.fan, .light, .rollo].contains(device.kind) && !device.isClimate &&
                !(device.controls.isEmpty && linkedSensors.contains(device.id))
        }
    }
    /// The temperature and humidity sensors (contract v1.9), in flatd's order.
    var climateSensors: [Device] { devices.filter(\.isClimateSensor) }
    var thermostats: [Device] { devices.filter(\.isThermostat) }
    /// The door and window contacts.
    var contacts: [Device] { devices.filter(\.isContact) }
    /// The flat's one temperature (the rule the 3D page shares), nil while no fixed sensor reports.
    var flatTemperature: FlatTemperature? { FlatTemperature(devices) }
    var cooking: FlatMode? { modes.first { $0.id == FlatMode.cookingID } }
    var isCooking: Bool { cooking?.active == true }
    var hasSnapshot: Bool { lastSeen != nil }
    /// Not live any more, the last state still shown, a new connection being made: "Reconnecting".
    var isReconnecting: Bool { link == .connecting && hasSnapshot }

    func device(_ id: String) -> Device? { devices.first { $0.id == id } }
    func motionLight(_ id: String) -> MotionLight? { motionLights.first { $0.id == id } }
    func motionLight(forLight id: String) -> MotionLight? { motionLights.first { $0.light == id } }

    /// A blind's position as shown: the finger's while it drags, the one asked for until flatd answered, else flatd's.
    func shownPosition(of rollo: Device) -> Int? { dragging[rollo.id] ?? pending[rollo.id] ?? rollo.state.position }

    // MARK: following flatd

    /// Starts following flatd (at launch and back in the foreground). Does nothing while it already does, without a
    /// pairing, or once retired.
    func start() {
        guard !isRetired, pairingID != nil, loop == nil else { return }
        if link != .live, !hasSnapshot { link = .connecting }
        if pathWatcher == nil {
            let updates = paths()
            pathWatcher = Task { [weak self] in
                for await path in updates {
                    guard !Task.isCancelled, let self else { return }
                    let previous = networkPath
                    networkPath = path
                    if let previous, previous.wifi != path.wifi {
                        replaceLoop()
                    }
                }
            }
        }
        replaceLoop()
        if troubleToken == nil {
            var token: Int32 = 0
            let status = notify_register_dispatch(FlatdConnection.troubleNotification, &token, .main) { [weak self] _ in
                Task { @MainActor in self?.sayTroubleFromOutside() }
            }
            if status == UInt32(NOTIFY_STATUS_OK) { troubleToken = token }
        }
    }

    private func replaceLoop(preferredHome: URL? = nil) {
        loopGeneration += 1
        loop?.cancel()
        if link == .live || link == .offline { link = .connecting }
        let generation = loopGeneration
        loop = Task { [weak self] in await self?.run(generation: generation, preferredHome: preferredHome) }
    }

    /// Stops following (the app went to the background, the screen went away). Whatever was live is only the last state
    /// seen now: back in the foreground the stream is checked again before "Live" shows (Codex's review, round 5).
    func stop() {
        loopGeneration += 1
        loop?.cancel()
        loop = nil
        pathWatcher?.cancel()
        pathWatcher = nil
        networkPath = nil
        if link == .live { link = .connecting }
        if let troubleToken { notify_cancel(troubleToken) }
        troubleToken = nil
    }

    /// Try again now (pull to refresh, the offline card's button).
    func retry() {
        stop()
        if link == .offline || link == .refused { link = .connecting }
        start()
    }

    /// Ends the store's part for good (`FlatSession`: Forget, a first pairing, a rebuilt app): its loop and every
    /// command under way are cancelled, its listeners dropped, its state cleared; what of it is still on its way finds
    /// it retired and changes nothing.
    func retire() {
        guard !isRetired else { return }
        isRetired = true
        stop()
        controlReloadTasks.values.forEach { $0.cancel() }
        controlReloadTasks.removeAll()
        tasks.values.forEach { $0.cancel() }
        tasks = [:]
        listeners = [:]
        devices = []
        modes = []
        motionLights = []
        scenes = []
        working = []
        settingLevel = [:]
        sendingTarget = [:]
        targetNotTaken = [:]
        targetAsked = [:]
        placing = [:]
        dragging = [:]
        pending = [:]
        pendingRequest = [:]
        renaming = [:]
        lines = [:]
        blindNewest = [:]
        alarm = nil
        armConfirmationExpiry?.cancel()
        armConfirmationExpiry = nil
        offer = nil
        lastSeen = nil
        link = .notSetUp
    }

    /// The saved pairing is no longer this store's: it retires, and the session builds the store for what is saved.
    private func handOver() {
        guard !isRetired else { return }
        retire()
        pairingChanged()
    }

    /// What the Keychain says of this store's pairing: here (with its newest key and address), unreadable just now
    /// (try again), or gone (nil, after `handOver`).
    private enum Reading {
        case here(FlatdPairing)
        case unreadable
        case gone
    }

    private func readPairing(_ reading: FlatdConnection.Saved) -> Reading {
        switch reading {
        case let .paired(saved) where saved.id == pairingID:
            learnEnrollment(reading)
            return .here(saved)
        case .unreadable: return .unreadable
        default:
            handOver()
            return .gone
        }
    }

    private func readSavedPairing() async throws -> FlatdConnection.Saved {
        let connection = connection
        return try await Deadline(after: .seconds(6)).blocking { _ in connection.saved }
    }

    /// Whether the loop of `generation` may still change the store.
    private func owns(_ generation: Int) -> Bool { generation == loopGeneration && !Task.isCancelled && !isRetired }

    private var routeReach: FlatdReach {
        var reach = reach
        if let path = networkPath?.routePath { reach.path = { path } }
        return reach
    }

    private static let choiceLimit = Duration.seconds(8)

    private func selectRoute(_ pairing: FlatdPairing, homeOnly: Bool = false) async throws
        -> HomeRoute.Selection<FlatdClient> {
        let limit = Self.choiceLimit
        return try await routeReach.select(pairing, deadline: Deadline(after: limit, clock: choiceClock),
                                           homeOnly: homeOnly, choiceLimit: limit, remoteOnlyChoiceLimit: limit)
    }

    private func gated(_ client: FlatdClient) -> FlatdClient {
        var client = client
        client.deadline = nil                  // The choice cap belongs to the probes, not to later requests.
        return client.gated(by: connection, marker: reach.marker)
    }

    private func unlockError() async -> FlatdError {
        let needsPasscode = reach.needsPasscode
        return await .awayNeedsUnlock(needsPasscode: Deadline(after: .seconds(1))
            .bestEffort(default: false) { _ in needsPasscode() })
    }

    private func run(generation: Int, preferredHome: URL?) async {
        defer { if generation == loopGeneration { loop = nil } }
        var failures = 0
        var preferredHome = preferredHome
        while owns(generation) {
            var streamEnded = false
            var healthyStreamEnded = false
            let reading = (try? await readSavedPairing()) ?? .unreadable
            guard owns(generation) else { return }
            switch readPairing(reading) {
            case .gone:
                return
            case .unreadable:
                Self.log.error("the pairing could not be read; trying again")
            case let .here(pairing):
                do {
                    let selection: HomeRoute.Selection<FlatdClient>
                    if let address = preferredHome {
                        preferredHome = nil
                        selection = .reached(FlatdClient(pairing, at: address, transport: transport))
                    } else {
                        selection = try await selectRoute(pairing)
                    }
                    guard owns(generation) else { return }
                    switch selection {
                    case .unreachable, .remoteDenied:
                        link = .offline
                    case let .reached(client):
                        try await follow(gated(client), streamPairing: pairing, generation: generation) { opened, healthy in
                            streamEnded = opened
                            healthyStreamEnded = healthy
                        }
                    }
                } catch FlatdError.refused {
                    guard owns(generation) else { return }
                    // Only a refusal of the still-saved key counts.
                    let current = (try? await readSavedPairing()) ?? .unreadable
                    guard owns(generation) else { return }
                    learnEnrollment(current)
                    if case let .paired(saved) = current, saved.id == pairing.id, saved.token == pairing.token {
                        Self.log.notice("flatd refused the key")
                        stop()
                        link = .refused
                        return
                    }
                } catch {}
            }
            guard owns(generation) else { return }
            if link == .live { link = .connecting }
            if healthyStreamEnded {
                failures = 0
                continue                         // The first choice after a healthy stream ends is immediate.
            }
            failures += 1
            if failures >= 2 || !hasSnapshot { link = .offline }
            // Allow one immediate retry when the first socket closes before the cold-start snapshot.
            if streamEnded && failures == 1 && !hasSnapshot { continue }
            try? await loopClock.sleepUntil(loopClock.now() + Self.pause(after: failures))
        }
    }

    private func lookForHome(since start: ContinuousClock.Instant, generation: Int) async {
        var next = start + homeProbeInterval
        while owns(generation) {
            do { try await loopClock.sleepUntil(next) } catch { return }
            guard owns(generation) else { return }
            if networkPath?.wifi == true {
                let reading = (try? await readSavedPairing()) ?? .unreadable
                guard owns(generation) else { return }
                if case let .paired(pairing) = reading, pairing.id == pairingID {
                    learnEnrollment(reading)
                    if case let .reached(home) = try? await selectRoute(pairing, homeOnly: true), owns(generation) {
                        replaceLoop(preferredHome: home.baseURL)
                        return
                    }
                }
            }
            // Skip missed ticks after a stall or suspension without moving the grid.
            let now = loopClock.now()
            repeat { next += homeProbeInterval } while next < now
        }
    }

    /// Reads scenes, then follows the stream until it ends. A home snapshot refreshes enrollment.
    private func follow(_ client: FlatdClient, streamPairing: FlatdPairing, generation: Int,
                        ended: (Bool, Bool) -> Void) async throws {
        var homeProbe: Task<Void, Never>?
        defer {
            homeProbe?.cancel()
            if liveBase?.owner == generation { liveBase = nil }
        }
        let answered: [FlatScene]
        do { answered = try await client.scenes() } catch FlatdError.unknown { answered = [] }   // a flatd without scenes
        guard owns(generation) else { return }
        scenes = answered
        // The stream (with the key in its header) starts inside the gate too: only while this pairing is saved.
        let prepared: any PreparedEvents
        do {
            prepared = try await client.openEvents(using: eventSource)
        } catch is Deadline.Expired {
            throw FlatdError.unreachable
        }
        var sawSnapshot = false
        defer { ended(prepared.hasOpened, sawSnapshot && prepared.wasHealthy) }
        for try await event in prepared.stream(route: client.route) {
            guard owns(generation) else { return }
            if case .snapshot = event {
                #if DEBUG
                await beforeApplyingSnapshot?()
                guard owns(generation) else { return }
                #endif
                // Each connection's first word: still this store's pairing? (Forget retires the store before anything
                // else, so this only guards a pairing changed outside the app's own flow.)
                let reading = (try? await readSavedPairing()) ?? .unreadable
                guard owns(generation) else { return }
                if case .gone = readPairing(reading) { return }
                apply(event)
                sawSnapshot = true
                link = .live
                if let route = client.route {
                    liveBase = LiveBase(address: client.baseURL, route: route, owner: generation)
                    switch route {
                    case .home:
                        refreshTurnOffKey()
                        perform { [weak self] in await self?.reconcileTurnOffKey(at: client) }
                        let enrollment = RemoteEnrollment.signal(snapshot: streamPairing, at: client.baseURL,
                                                                 connection: connection, transport: transport)
                        Task { [weak self] in
                            await enrollment.value
                            guard let self, !isRetired else { return }
                            let reading = (try? await readSavedPairing()) ?? .unreadable
                            guard !isRetired else { return }
                            // Enrollment can also update the saved home address.
                            learnEnrollment(reading, refreshSettings: true)
                        }
                    case .remote:
                        refreshTurnOffKey()
                        if homeProbe == nil {
                            let start = loopClock.now()
                            homeProbe = Task { [weak self] in
                                await self?.lookForHome(since: start, generation: generation)
                            }
                        }
                    }
                }
                sayTroubleFromOutside()
            } else {
                apply(event)
            }
        }
        throw FlatdError.unreachable            // the stream ended: reconnect
    }

    private func clearTrouble(mode: String, pairing: UUID, active: Bool) {
        let connection = connection
        let at = Date.now
        perform { [weak self] in
            let cleared = await Deadline(after: .seconds(6)).bestEffort(default: false) { hold in
                try connection.clearTrouble(mode: mode, pairing: pairing, now: active, through: at, hold: hold)
            }
            if cleared, mode == FlatMode.cookingID { self?.requestControlReload(ArestiaControlKind.cooking) }
        }
    }

    /// Cooking changed outside the app (a control, a Shortcut) while devices did not follow, and it still describes
    /// cooking as flatd has it: said once here (on each snapshot, and as soon as a control or Shortcut keeps one while
    /// the app follows flatd). The control goes on showing it until cooking changes.
    func sayTroubleFromOutside() {
        guard !isRetired, hasSnapshot, let pairingID, let cooking,
              let trouble = connection.trouble(mode: cooking.id, active: cooking.active, pairing: pairingID),
              !connection.hasSaid(trouble) else { return }
        connection.markSaid(trouble)
        offer = UndoOffer(message: FlatWords.troubleFromOutside(trouble))
    }

    /// Hears every change of the flat from now on, in flatd's own form: the stream's events, and the state a command's
    /// answer brought. Nil (nothing is heard) once the store is retired, which drops every listener. Keep the token;
    /// `unlisten` ends it.
    func listen(_ listener: @escaping @MainActor (FlatEvent) -> Void) -> UUID? {
        guard !isRetired else { return nil }
        let token = UUID()
        listeners[token] = listener
        return token
    }

    func unlisten(_ token: UUID) { listeners[token] = nil }

    private func tell(_ event: FlatEvent) {
        for listener in listeners.values { listener(event) }
    }

    /// The whole state now, as a snapshot event (for a listener that starts, or the page after it loaded); nil once
    /// the store is retired.
    var snapshot: FlatEvent? {
        isRetired ? nil : .snapshot(devices: devices, modes: modes, motionLights: motionLights, alarm: alarmSnapshot)
    }

    private var alarmSnapshot: AlarmSnapshot { alarm.map(AlarmSnapshot.present) ?? .absent }

    /// One event of the stream (also called by the tests). Listeners hear it once; a snapshot as the whole state (a
    /// snapshot without modes keeps the modes known).
    func apply(_ event: FlatEvent, at now: Date = .now) {
        guard !isRetired else { return }
        let before = controlState
        switch event {
        case let .snapshot(devices, modes, motionLights, alarm):
            snapshots += 1
            self.devices = devices
            if let modes { self.modes = modes }
            self.motionLights = motionLights ?? []
            self.alarm = alarm.alarm
            armConfirmation = nil
            // A snapshot says what is, not what happened: it keeps a target not taken while that still holds, and never
            // finds a new one (a pending target gone across a reconnect may as well be flatd's restart).
            targetNotTaken = targetNotTaken.filter { id, notTaken in
                devices.first { $0.id == id }.map { notTaken.holds(in: $0.state) } ?? false
            }
            // A target asked for stays awaited only while flatd still has it pending (or the request is on its way).
            targetAsked = targetAsked.filter { id, asked in
                sendingTarget[id] != nil || devices.first { $0.id == id }?.state.pendingTargetC
                    .map { ThermostatTarget.same($0, asked) } == true
            }
            if let pairingID {
                enqueueNameWrite { connection, hold in connection.remember(devices, for: pairingID, hold: hold) }
            }
            lastSeen = now
            tell(.snapshot(devices: self.devices, modes: self.modes, motionLights: self.motionLights, alarm: alarmSnapshot))
        case let .state(id, patch, _):
            guard let index = devices.firstIndex(where: { $0.id == id }) else { return }
            revisions[id, default: 0] += 1
            let earlier = devices[index].state
            devices[index].state = earlier.merging(patch)
            if devices[index].isThermostat { followTarget(id, before: earlier, patch: patch) }
            // flatd confirms the position asked for (as its target, or the blind is there): its state is shown now.
            if let asked = pending[id], patch.target == asked || (patch.position == asked && patch.moving == nil) {
                pending[id] = nil
                pendingRequest[id] = nil
            }
            lastSeen = now
            tell(event)
        case let .mode(mode):
            revisions["mode:" + mode.id, default: 0] += 1
            store(mode)
            lastSeen = now
            tell(event)
            // A control's trouble may have been kept before this event arrived (round 7): said now, if it fits.
            if mode.id == FlatMode.cookingID { sayTroubleFromOutside() }
        case let .motionLight(light, _):
            revisions[motionLightKey(light.id), default: 0] += 1
            store(light)
            lastSeen = now
            tell(event)
        case let .device(renamed, source):
            // Renamed, whoever did it (this app, another phone, Claude): the new name everywhere, its state as it was.
            guard let index = devices.firstIndex(where: { $0.id == renamed.id }) else { return }
            revisions["label:" + renamed.id, default: 0] += 1
            devices[index] = devices[index].named(like: renamed)
            if renaming[renamed.id] == renamed.label { renaming[renamed.id] = nil }
            // Only this device's name is kept: the app's list of the others may be older than the names kept.
            if let pairingID {
                let device = devices[index]
                enqueueNameWrite { connection, hold in connection.rememberName(of: device, for: pairingID, hold: hold) }
            }
            lastSeen = now
            tell(.device(devices[index], source: source))
        case let .alarm(alarm):
            revisions[Self.alarmKey, default: 0] += 1
            self.alarm = alarm
            armConfirmation = nil
            lastSeen = now
            tell(event)
        case .other:
            return
        }
        reloadChangedControls(since: before)
    }

    /// What the Control Center controls show: when it changes here, they are asked to read again (a blind's control
    /// shows its name too).
    private typealias ControlState = (cooking: Bool, fans: Bool, blinds: [String: RolloControlState])

    private var controlState: ControlState {
        let blinds = rollos.reduce(into: [String: RolloControlState]()) { states, blind in
            if let open = RolloOpenness.isOpen(blind.state) {
                states[blind.id] = .blind(name: blind.label, isOpen: open)
            } else {
                states[blind.id] = .unknown(name: blind.label)
            }
        }
        return (isCooking, fans.contains { $0.state.on == true }, blinds)
    }

    private func reloadChangedControls(since before: ControlState) {
        let after = controlState
        if before.cooking != after.cooking { requestControlReload(ArestiaControlKind.cooking) }
        if before.fans != after.fans { requestControlReload(ArestiaControlKind.fans) }
        if before.blinds != after.blinds { requestControlReload(ArestiaControlKind.rollo) }
    }

    /// Reload at once when possible, with one trailing reload for requests during the five-second interval.
    private func requestControlReload(_ kind: String) {
        guard !isRetired, controlReloadTasks[kind] == nil else { return }
        let now = loopClock.now()
        if let lastControlReload = lastControlReloads[kind], now < lastControlReload + .seconds(5) {
            let next = lastControlReload + .seconds(5)
            controlReloadTasks[kind] = Task { [weak self, loopClock] in
                do { try await loopClock.sleepUntil(next) } catch { return }
                guard let self, !Task.isCancelled, !isRetired else { return }
                controlReloadTasks[kind] = nil
                lastControlReloads[kind] = loopClock.now()
                reloadControl(kind)
            }
        } else {
            lastControlReloads[kind] = now
            reloadControl(kind)
        }
    }

    /// Where the stream stood for a device or mode when a command was sent.
    nonisolated struct Stamp: Equatable, Sendable {
        let snapshots: Int
        let revision: Int
    }

    func stamp(_ key: String) -> Stamp { Stamp(snapshots: snapshots, revision: revisions[key, default: 0]) }

    /// A device as a command's answer brought it, unless the stream brought newer news of it since the command was sent
    /// (`stamp`), or the answer is older than what is shown.
    private func take(_ device: Device, since stamp: Stamp) {
        guard stamp == self.stamp(device.id) else { return }
        takeUnlessOlder(device)
    }

    /// After a state event of a thermostat: flatd gave up on the target this phone asked for last (said in its row), an
    /// earlier give-up no longer holds, or the target asked for is no longer awaited (reported, or replaced elsewhere
    /// once this phone's request was answered).
    private func followTarget(_ id: String, before: DeviceState, patch: DeviceState) {
        guard let state = device(id)?.state else { return }
        let gaveUp = TargetNotTaken(asked: targetAsked[id], before: before, patch: patch, after: state)
        targetNotTaken[id] = gaveUp ?? targetNotTaken[id].flatMap { $0.holds(in: state) ? $0 : nil }
        if let asked = targetAsked[id],
           gaveUp != nil || (sendingTarget[id] == nil && !TargetNotTaken.stillAwaited(asked, in: state)) {
            targetAsked[id] = nil
        }
    }

    /// A device as flatd reported it, unless what is shown is newer by flatd's own `updated_at`.
    private func takeUnlessOlder(_ device: Device) {
        guard let index = devices.firstIndex(where: { $0.id == device.id }) else { return }
        if let incoming = device.state.updatedAt, let current = devices[index].state.updatedAt, incoming < current {
            return
        }
        let before = controlState
        devices[index].state = devices[index].state.merging(device.state)
        if let notTaken = targetNotTaken[device.id], !notTaken.holds(in: devices[index].state) {
            targetNotTaken[device.id] = nil
        }
        tell(.state(id: device.id, state: device.state, source: "api"))
        reloadChangedControls(since: before)
    }

    /// A mode as a command's answer brought it, unless the stream brought newer news of it meanwhile.
    private func take(_ mode: FlatMode, since stamp: Stamp) {
        guard stamp == self.stamp("mode:" + mode.id) else { return }
        let before = controlState
        store(mode)
        tell(.mode(mode))
        reloadChangedControls(since: before)
    }

    /// A device's names as a rename's answer brought them, unless the stream brought newer news of its name meanwhile.
    /// Kept for Shortcuts and the controls only over the names kept when the request left (`namesSince`): names kept
    /// since then (a picker or a control read flatd's list while the stream was down) may be newer than this answer, so
    /// they stay and flatd is asked once more (`readNameAgain`), whose answer settles it (Codex's review of the
    /// renaming, round 3, finding 3).
    private func takeName(_ device: Device, since stamp: Stamp, namesSince version: UUID?, readsAgain: Bool = true) {
        guard stamp == self.stamp("label:" + device.id), let index = devices.firstIndex(where: { $0.id == device.id })
        else { return }
        let before = controlState
        devices[index] = devices[index].named(like: device)
        if let pairingID {
            let named = devices[index]
            enqueueNameWrite { connection, hold in
                connection.rememberName(of: named, for: pairingID, unchangedSince: version, hold: hold)
            } after: { [weak self] unchanged in
                guard let self, readsAgain, !unchanged, stamp == self.stamp("label:" + device.id) else { return }
                readNameAgain(device.id)
            }
        }
        tell(.device(devices[index], source: "api"))
        reloadChangedControls(since: before)
    }

    private func store(_ mode: FlatMode) {
        if let index = modes.firstIndex(where: { $0.id == mode.id }) { modes[index] = mode } else { modes.append(mode) }
    }

    /// "Didn't answer: Fan 2." for the devices a mode or scene could not reach; nil when all followed.
    private func store(_ motionLight: MotionLight) {
        if let index = motionLights.firstIndex(where: { $0.id == motionLight.id }) {
            motionLights[index] = motionLight
        } else {
            motionLights.append(motionLight)
        }
    }

    func failureLine(_ ids: [String], language: AppLanguage = .current) -> String? {
        guard !ids.isEmpty else { return nil }
        let names = ids.map { id in device(id)?.label ?? id }.joined(separator: ", ")
        return language.string("Didn't answer: \(names).")
    }

    // MARK: pairing codes

    /// Where among these addresses the flatd of this pairing code answers (its identity proved by the transport, its
    /// health asked without the key); nil when nowhere.
    func locate(_ code: PairingCode, among candidates: [URL]) async -> URL? {
        let transport = transport
        return await FlatdReach.find(among: candidates) {
            FlatdClient(baseURL: $0, token: code.token, pin: code.pin, transport: transport)
        }?.baseURL
    }

    /// Whether a code with this pin is another flat than this store's: then it is refused (one flat per install).
    func isAnotherFlat(_ pin: FlatdPin) -> Bool { self.pin.map { $0 != pin } ?? false }

    /// Checks a pairing code's key with flatd at this address (`GET /api/devices`; the transport accepts only a server
    /// holding the code's pin) and keeps it when flatd answers. Returns why not: `.unreachable` when flatd is not there
    /// (nothing, or something without its key), `.refused` when flatd itself does not know the key, `.anotherFlat` for
    /// a code of another flat while one is paired (nothing is asked), `.notPossible` when the store retired meanwhile.
    ///
    /// - A store with no pairing makes the first one, saved only while nothing usable is saved; the session then builds
    ///   the store for it (this one retires).
    /// - A code of this store's flat (the same identity) renews key and address in place; the stream starts again with
    ///   the new key, and the 3D page loads again.
    /// - Another flat is never paired in place: that takes Forget first (`FlatSession.forget`).
    func connect(to baseURL: URL, token: String, pin: FlatdPin,
                 renewalClock: Deadline.Clock = .continuous) async -> FlatdError? {
        guard !isRetired else { return .notPossible }
        if isAnotherFlat(pin) { return .anotherFlat }
        let candidate = FlatdClient(baseURL: baseURL, token: token, pin: pin, transport: transport)
        do {
            try await candidate.verify()
            guard !Task.isCancelled, !isRetired else { return .notPossible }
            let version = connection.devicesVersion
            let devices: [Device]
            if let pairingID {
                let connection = connection
                let saved = try await Deadline(after: .seconds(candidate.readTimeout)).blocking { _ in
                    try connection.current()
                }
                guard !Task.isCancelled, !isRetired else { return .notPossible }
                guard saved.id == pairingID else { return .notPaired }
                guard saved.pin == pin else { return .anotherFlat }
                learnEnrollment(.paired(saved))
                devices = try await FlatdClient.verifyRenewal(of: saved, at: baseURL, token: token,
                                                               connection: connection, transport: transport)
            } else {
                devices = try await candidate.devices()
            }
            let found = Found(devices: devices, version: version)
            // The screen went away, or the store's part ended meanwhile: this attempt keeps nothing.
            guard !Task.isCancelled, !isRetired else { return .notPossible }
            if let pairingID {
                return try await renew(pairingID, baseURL: baseURL, token: token, pin: pin, found: found,
                                       deadline: Deadline(after: .seconds(candidate.readTimeout), clock: renewalClock))
            }
            return try await pairFirst(baseURL: baseURL, token: token, pin: pin, found: found)
        } catch let error as FlatdError {
            return error
        } catch is Deadline.Expired {
            return .unreachable
        } catch is CancellationError {
            return .notPossible
        } catch {
            return .invalidAnswer     // the Keychain refused to save or to delete an unusable item
        }
    }

    /// The devices a pairing code's check read, and the version of the names kept when it began: kept only while no
    /// newer names were (`FlatdConnection.remember(_:for:readSince:)`).
    fileprivate struct Found: Sendable {
        let devices: [Device]
        let version: UUID?
    }

    /// A fresh code of this store's flat: written over the version read (a control that only moved the address
    /// meanwhile is written over too, after reading again).
    private func renew(_ id: UUID, baseURL: URL, token: String, pin: FlatdPin, found: Found,
                       deadline: Deadline) async throws -> FlatdError? {
        let connection = connection
        for _ in 0..<3 {
            // Once admitted, the store waits for the CAS result so it can reconcile even after expiry or cancellation.
            let outcome = await deadline.blockingOutcome(finishAdmittedWork: true) { hold in
                let current = try connection.current()
                guard current.id == id else { throw FlatdError.notPaired }
                guard current.pin == pin else { throw FlatdError.anotherFlat }
                var renewed = FlatdPairing(baseURL: baseURL, token: token, pin: pin, id: id)
                renewed.remote = current.remote
                do { return try connection.renew(current, with: renewed, hold: hold) }
                catch is FlatdDispatchLock.Unavailable { return false }
            }
            let updated = try outcome.result.get()
            if updated {
                if !FlatSession.completeRenewal(from: self, found: found) {
                    applyRenewal(found)
                    ArestiaControlKind.all.forEach { requestControlReload($0) }
                }
                return nil
            }
            guard !isRetired else { return .notPossible }
        }
        return .notPossible
    }

    fileprivate func applyRenewal(_ found: Found) {
        guard !isRetired, let pairingID else { return }
        enqueueNameWrite { connection, hold in
            _ = connection.remember(found.devices, for: pairingID, readSince: found.version, hold: hold)
        }
        credentials += 1
        stop()
        if link == .refused || !hasSnapshot { link = .connecting }
        start()
    }

    /// The first pairing, from a store with none: saved only while nothing usable is saved (an item that is no pairing,
    /// from an old build, is replaced); then the session takes over with a store for it.
    private func pairFirst(baseURL: URL, token: String, pin: FlatdPin, found: Found) async throws -> FlatdError? {
        let connection = connection
        switch connection.saved {
        case .none: break
        case .invalid:
            try await connection.forgetSavedPairing(onlyIfInvalid: true)
            guard !Task.isCancelled, !isRetired else { return .notPossible }
        case .unreadable: return .pairingUnreadable
        case .paired:
            handOver()                                  // paired meanwhile: the session follows that one
            return .notPossible
        }
        let fresh = FlatdPairing(baseURL: baseURL, token: token, pin: pin)
        guard try connection.pairNew(fresh) else {
            handOver()
            return .notPossible
        }
        _ = await Deadline(after: .seconds(6)).bestEffort(within: .seconds(6), default: false) { hold in
            connection.remember(found.devices, for: fresh.id, readSince: found.version, hold: hold)
        }
        Self.log.notice("paired with a flat")
        handOver()
        ArestiaControlKind.all.forEach { reloadControl($0) }
        return nil
    }

    // MARK: commands

    /// A fan on (for `minutes`, nil: until off) or off.
    func setFan(_ id: String, on: Bool, minutes: Int? = nil) {
        guard !isWorking("level:" + id) else { return }
        send("power:" + id, affects: id) { client in
            try await client.send(.power(on: on, seconds: minutes.map { $0 * 60 }), to: id)
        } done: { device, stamp in
            self.take(device, since: stamp)
        }
    }

    func isWorkingOnLight(_ id: String) -> Bool { isWorking("power:" + id) }

    func setLight(_ id: String, on: Bool) {
        sendLight(id, command: .light(on: on, fade: 1))
    }

    func setBrightness(_ id: String, _ percent: Int) {
        sendLight(id, command: .light(on: true, brightness: min(100, max(1, percent)), fade: 0.5))
    }

    func previewBrightness(_ id: String, _ percent: Int) {
        sendLight(id, command: .light(on: true, brightness: min(100, max(1, percent)), fade: 0.5, seconds: 20),
                  onlyWhileOff: true)
    }

    private func sendLight(_ id: String, command: DeviceCommand, onlyWhileOff: Bool = false) {
        func canSend() -> Bool {
            guard let light = device(id), light.isDimmable, light.state.online else { return false }
            return !onlyWhileOff || light.state.on == false
        }
        guard canSend() else { return }
        send("power:" + id, affects: id, stillWanted: canSend) { client in
            try await client.send(command, to: id)
        } done: { device, stamp in
            self.take(device, since: stamp)
        }
    }

    nonisolated enum ScheduleSave: Equatable, Sendable {
        case saved, problems([MotionLight.Problem]), changedElsewhere, failed
    }

    func setMotionEnabled(_ id: String, _ enabled: Bool) async -> ScheduleSave {
        await updateMotionLight(id, patch: .init(enabled: enabled))
    }

    func saveSchedule(_ id: String, _ schedule: MotionLight.Schedule, revision: Int) async -> ScheduleSave {
        await updateMotionLight(id, patch: .init(schedule: schedule, revision: revision))
    }

    func isWorkingOnMotion(_ id: String) -> Bool { isWorking(motionLightKey(id)) }

    private func motionLightKey(_ id: String) -> String { "motion-light:" + id }

    private func updateMotionLight(_ id: String, patch: MotionLight.Patch) async -> ScheduleSave {
        let key = motionLightKey(id)
        return await withCheckedContinuation { continuation in
            var result: ScheduleSave = .failed
            let accepted = send(key, affects: key, finished: { continuation.resume(returning: result) }) { client in
                try await client.updateMotionLight(id, patch)
            } done: { answer, stamp in
                switch answer {
                case let .saved(light):
                    self.take(light, for: key, since: stamp)
                    result = .saved
                case let .problems(problems):
                    result = .problems(problems)
                case let .changedElsewhere(light):
                    self.take(light, for: key, since: stamp)
                    result = .changedElsewhere
                }
            }
            if !accepted { continuation.resume(returning: .failed) }
        }
    }

    private func take(_ light: MotionLight, for key: String, since stamp: Stamp) {
        let current = motionLight(light.id)
        let currentStamp = self.stamp(key)
        // The stream can report a phase boundary during the request. A newer settings revision still takes precedence.
        let newer = stamp.snapshots == currentStamp.snapshots && (light.revision ?? -1) > (current?.revision ?? -1)
        guard stamp == currentStamp || newer else { return }
        store(light)
        tell(.motionLight(light, source: "api"))
    }

    func setLevel(_ id: String, level: String) {
        func needsLevel() -> Bool {
            guard let light = device(id), light.hasLevels, light.levels?.contains(level) == true else { return false }
            return light.selectedLevel != level
        }
        guard !isWorking("power:" + id), needsLevel() else { return }
        let accepted = send("level:" + id, affects: id, stillWanted: needsLevel) { client in
            try await client.setLevel(id: id, level: level)
        } done: { device, stamp in
            self.take(device, since: stamp)
            self.settingLevel[id] = nil
        } failed: {
            self.settingLevel[id] = nil
        } recover: { error, client, _ in
            // After a 502 the stream may have missed flatd's final state, or brought only a snapshot taken while the
            // lamp was still stepping: read it once and keep whichever state flatd wrote last.
            guard case .failed(status: 502, _) = error,
                  let device = try? await client.device(id), !self.isRetired else { return }
            self.takeUnlessOlder(device)
        }
        if accepted { settingLevel[id] = level }
    }

    /// Up, down, favourite or Stop: after the blind's earlier commands, and in place of any still waiting.
    func moveRollo(_ id: String, _ command: RolloCommand) {
        dragging[id] = nil
        pending[id] = nil
        pendingRequest[id] = nil
        moveRequests += 1
        let request = moveRequests
        sendToBlind(id, request: request) { client in
            try await client.send(.rollo(command), to: id)
        } done: { device, stamp in
            self.take(device, since: stamp)
        } failed: {}
    }

    /// A blind's command, in line behind the blind's earlier ones and skipped when a newer one came before its turn.
    @discardableResult
    private func sendToBlind(_ id: String, request: Int,
                             _ work: @escaping @Sendable (FlatdClient) async throws -> Device,
                             done: @escaping @MainActor (Device, Stamp) -> Void,
                             failed: @escaping @MainActor () -> Void) -> Bool {
        blindNewest[id] = request
        return send("rollo:" + id, affects: id, blocking: false,
                    stillWanted: { [weak self] in self?.blindNewest[id] == request },
                    work, done: done, failed: failed)
    }

    /// While a finger drags a blind: shown at once, sent when it lets go (`setRollo(_:position:)`).
    func drag(_ id: String, to position: Int) {
        dragging[id] = min(100, max(0, position))
    }

    /// The finger left without letting go on the blind (the gesture was cancelled): flatd's position again.
    func endDrag(_ id: String) {
        dragging[id] = nil
    }

    /// The finger let go (or VoiceOver adjusted it): sent, and shown as asked for until flatd answered; a failure puts
    /// flatd's position back, with the reason in the line at the bottom.
    func setRollo(_ id: String, position: Int) {
        let position = min(100, max(0, position))
        dragging[id] = nil
        moveRequests += 1
        let request = moveRequests
        let sent = sendToBlind(id, request: request) { client in
            try await client.send(.position(position), to: id)
        } done: { device, stamp in
            self.take(device, since: stamp)
            self.settle(id, request: request)                           // flatd has it now (moving, target)
        } failed: {
            self.settle(id, request: request)
        }
        if sent {
            pending[id] = position
            pendingRequest[id] = request
        }
    }

    /// A blind's request was answered: its position asked for is no longer shown, unless a newer request replaced it.
    private func settle(_ id: String, request: Int) {
        guard pendingRequest[id] == request else { return }
        pending[id] = nil
        pendingRequest[id] = nil
    }

    /// Cooking on or off (any mode). Ending cooking offers Undo, which starts it again. Devices that did not follow are
    /// named (flatd changes the mode anyway).
    func setMode(_ id: String, active: Bool) {
        send("mode:" + id, affects: "mode:" + id) { client in
            try await client.setMode(id, active: active)
        } done: { answer, stamp in
            let (mode, failed) = answer
            self.take(mode, since: stamp)
            // The app says its own failures; an older trouble kept outside the app is moot now.
            if let pairing = self.pairingID, failed.isEmpty {
                self.clearTrouble(mode: id, pairing: pairing, active: mode.active)
            }
            if let line = self.failureLine(failed) {
                self.offer = UndoOffer(message: line)
            } else if id == FlatMode.cookingID, !active {
                self.offer = UndoOffer(message: FlatWords.cookingEnded()) { [weak self] in
                    #if DEBUG && ARESTIA_GATE
                    let timing = GateAction.cooking(id)
                    guard let self, !self.isRetired else {
                        timing?.ended(.cancelled)
                        return
                    }
                    GateAction.$current.withValue(timing) { self.setMode(id, active: true) }
                    #else
                    guard let self, !self.isRetired else { return }
                    self.setMode(id, active: true)
                    #endif
                }
            }
        }
    }

    // MARK: the alarm (contract v1.11; design 423, decisions 2, 3, 5 and 11)

    static let alarmKey = "alarm"
    /// While Face ID or the passcode is asked before turning off.
    static let alarmCheckKey = "alarm-owner"

    var alarmActions: [AlarmAction] {
        guard link == .live, let alarm else { return [] }
        return AlarmWords.actions(alarm, route: activeRoute)
    }

    var spinningAlarmAction: AlarmAction? { isWorkingOnAlarm ? tappedAlarmAction : nil }

    func canPerformAlarmAction(_ action: AlarmAction) -> Bool {
        !isWorkingOnAlarm && alarmActions.contains(action) && !(action.needsHome && alarmOffNeedsHome)
    }

    func performAlarmAction(_ action: AlarmAction) {
        guard canPerformAlarmAction(action) else { return }
        if let mode = action.armMode { armAlarm(mode: mode) }
        else { disarmAlarm() }
        tappedAlarmAction = action
    }

    /// Requests the mode selected on the card. Only the server's reply changes what the card shows.
    func armAlarm(mode: AlarmArmMode = .leave) {
        guard link == .live, !isWorkingOnAlarm else { return }
        tappedAlarmAction = nil
        armConfirmation = nil
        arm(mode: mode, accepting: nil)
    }

    /// "Arm anyway": only for the question still on screen (asked live, nothing newer of the alarm heard since, less
    /// than a minute ago); otherwise nothing is sent and the card shows the alarm as it is.
    func armAnyway(_ confirmation: AlarmArmConfirmation) {
        armConfirmation = nil
        guard !isWorkingOnAlarm, canConfirmArm(confirmation) else { return }
        tappedAlarmAction = nil
        arm(mode: confirmation.mode, accepting: confirmation)
    }

    private func canConfirmArm(_ confirmation: AlarmArmConfirmation) -> Bool {
        guard link == .live, let alarm, confirmation.stamp == stamp(Self.alarmKey),
              confirmation.isFresh(at: loopClock.now()) else { return false }
        return alarm.state == .off || (alarm.state == .armed && alarm.mode == .home && confirmation.mode == .away)
    }

    /// Posts arm. With `accepting` (the person said "Arm anyway" to that list), flatd is asked once more without
    /// accepting anything, and `accept_unwatched` (flatd's yes to whatever is unwatched) goes only when what flatd names
    /// now lies within what the person agreed to; anything new is asked again (review #1, #12).
    private func arm(mode: AlarmArmMode, accepting: AlarmArmConfirmation?) {
        send(Self.alarmKey, affects: Self.alarmKey, stillWanted: { [weak self] in
            guard let accepting else { return true }
            return self?.canConfirmArm(accepting) == true
        }) { [weak self] client in
            let answer = try await client.armAlarm(mode: mode, acceptUnwatched: false)
            guard let accepting, case let .unwatched(items, _) = answer,
                  FlatAlarm.Item.all(items, within: accepting.items) else { return answer }
            guard await self?.canConfirmArm(accepting) == true else { throw Superseded() }
            return try await client.armAlarm(mode: mode, acceptUnwatched: true)
        } done: { answer, stamp in
            switch answer {
            case let .done(alarm): self.take(alarm, since: stamp)
            case let .unwatched(items, message):
                // A refusal older than what the stream said since (flatd armed meanwhile) or heard while not live
                // asks nothing.
                guard stamp == self.stamp(Self.alarmKey), self.link == .live else { return }
                self.ask(AlarmArmConfirmation(items: items, mode: mode, message: message, stamp: stamp,
                                              askedAt: self.loopClock.now()))
            }
        }
    }

    /// Shows "Arm anyway?" and closes it by itself after `AlarmArmConfirmation.lifetime`.
    private func ask(_ confirmation: AlarmArmConfirmation) {
        armConfirmation = confirmation
        armConfirmationExpiry?.cancel()
        armConfirmationExpiry = Task { [weak self, loopClock] in
            do { try await loopClock.sleepUntil(confirmation.askedAt + AlarmArmConfirmation.lifetime) } catch { return }
            guard let self, armConfirmation == confirmation else { return }
            armConfirmation = nil
        }
    }

    var alarmOffNeedsHome: Bool { activeRoute == .remote && turnOffKeyID == nil }

    /// The last alarm state heard was entry or alarm, live or not: Home's "All quiet" would be wrong then (the card
    /// says what is going on, or that the state is unknown without a connection).
    var alarmHidesAllQuiet: Bool { alarm?.state.isUrgent == true }

    var isWorkingOnAlarm: Bool { isWorking(Self.alarmKey) || isWorking(Self.alarmCheckKey) }

    func disarmAlarm() {
        guard let alarm, link == .live, !isWorkingOnAlarm, !isRetired, !isSettingUpTurnOff else { return }
        tappedAlarmAction = nil
        if activeRoute == .home, alarm.state == .exiting {
            sendDisarm(asked: nil)
            return
        }
        guard refreshTurnOffKey() else { return }
        guard !alarmOffNeedsHome else {
            offer = UndoOffer(message: AlarmWords.offNeedsHome())
            return
        }
        if let keyID = turnOffKeyID, let turnOffSigner {
            working.insert(Self.alarmCheckKey)
            perform { [weak self] in
                await self?.turnOff(asked: alarm, keyID: keyID, signer: turnOffSigner)
            }
        } else {
            legacyDisarm(asked: alarm)
        }
    }

    /// Cancel while arming uses flatd's state-limited command; other home disarms need a fresh owner check.
    private func legacyDisarm(asked: FlatAlarm) {
        guard asked.state != .exiting else {
            sendDisarm(asked: nil)
            return
        }
        working.insert(Self.alarmCheckKey)
        perform { [weak self] in
            await self?.confirmAndSendDisarm(asked: asked)
        }
    }

    private func confirmAndSendDisarm(asked: FlatAlarm) async {
        defer { working.remove(Self.alarmCheckKey) }
        let check = await confirmOwner(AlarmWords.ownerCheckReason())
        guard !isRetired, !Task.isCancelled else { return }
        switch check {
        case .confirmed: sendDisarm(asked: asked)   // checked again for `asked` before it is sent
        case .cancelled: return                     // nothing sent; iOS said what went wrong
        case .unavailable: offer = UndoOffer(message: AlarmWords.ownerCheckUnavailable())
        case .notNow: offer = UndoOffer(message: AlarmWords.ownerCheckNotNow())
        }
    }

    private func disarmHold(_ asked: FlatAlarm) -> AlarmDisarmHold? {
        AlarmDisarmHold.check(asked: asked, now: alarm, live: link == .live)
    }

    /// `asked`: the alarm the owner confirmed turning off, checked again when the command's turn comes and just before
    /// it is sent; nil: Cancel while arming, which flatd limits to arming (`{"from": "exiting"}`).
    private func sendDisarm(asked: FlatAlarm?) {
        let homeOnly = AlarmWords.offNeedsHome()
        send(Self.alarmKey, affects: Self.alarmKey, stillWanted: { [weak self] in
            guard let self, let asked, let hold = disarmHold(asked) else { return true }
            // The one time it says no: the command ends here, unsent, and the line says why.
            offer = UndoOffer(message: AlarmWords.disarmHeld(hold))
            return false
        }) { client in
            // A route chosen on the way (the stream had dropped) may be the remote one: never sent there.
            guard client.route == .home else { throw FlatdError.failed(status: 403, message: homeOnly) }
            return try await client.disarmAlarm(fromExiting: asked == nil)
        } done: { answer, stamp in
            switch answer {
            case let .done(alarm): self.take(alarm, since: stamp)
            case let .noLongerArming(alarm):
                self.take(alarm, since: stamp)
                self.offer = UndoOffer(message: AlarmWords.armingAlreadyEnded())
            }
        }
    }

    /// The alarm as an answer brought it, unless the stream brought newer news of it since the request left.
    private func take(_ alarm: FlatAlarm, since stamp: Stamp) {
        guard stamp == self.stamp(Self.alarmKey) else { return }
        self.alarm = alarm
        armConfirmation = nil
        tell(.alarm(alarm))
    }

    // MARK: turn-off key

    private static func makeTurnOffSigner(pairingID: UUID) -> any AlarmTurnOffKey {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-fakeTurnOffSigner") {
            return FakeAlarmTurnOffKey(pairingID: pairingID)
        }
        #endif
        return SecureEnclaveTurnOffKey(pairingID: pairingID)
    }

    /// Only the public key's identifier is retained here. The candidate itself is already permanent in the Keychain
    /// before the enrol request. A home status read can confirm it even after an interrupted request or app restart.
    private var confirmedTurnOffID: String? {
        get { pairingID.flatMap { UserDefaults.standard.string(forKey: "TurnOffKey.\($0)") } }
        set {
            if let pairingID { UserDefaults.standard.set(newValue, forKey: "TurnOffKey.\(pairingID)") }
        }
    }

    private func localTurnOffKey() throws -> TurnOffKeyID? {
        try turnOffSigner?.publicKey().map(TurnOffKeyID.init(spki:))
    }

    @discardableResult
    func refreshTurnOffKey() -> Bool {
        guard let confirmedTurnOffID else {
            turnOffKeyID = nil
            return true
        }
        do {
            let local = try localTurnOffKey()
            turnOffKeyID = local.flatMap { $0.hex == confirmedTurnOffID ? $0 : nil }
        } catch TurnOffKeyError.cancelled {
            return false
        } catch {
            turnOffKeyID = nil
        }
        return true
    }

    func forgetTurnOffKey() {
        turnOffKeyEpoch &+= 1
        try? turnOffSigner?.delete()
        confirmedTurnOffID = nil
        turnOffKeyID = nil
    }

    private func confirmTurnOffKey(_ keyID: TurnOffKeyID) {
        turnOffKeyEpoch &+= 1
        confirmedTurnOffID = keyID.hex
        turnOffKeyID = keyID
        turnOffNeedsSetup = false
    }

    /// A remote status is a recovery hint only. The key can be removed automatically only after flatd's home TLS
    /// identity has authenticated a status for this same local key.
    private func applyTurnOffStatus(_ status: FlatdClient.TurnOffStatus, keyID: TurnOffKeyID, route: HomeRoute?) {
        guard route == .home, !isRetired, !Task.isCancelled, (try? localTurnOffKey()) == keyID else { return }
        if status.matches(keyID) {
            confirmTurnOffKey(keyID)
        } else if confirmedTurnOffID == keyID.hex {
            forgetTurnOffKey()
            turnOffNeedsSetup = true
        }
    }

    private func reconcileTurnOffKey(at client: FlatdClient) async {
        guard !isSettingUpTurnOff, !isWorkingOnAlarm, client.route == .home,
              turnOffSigner?.allows(client.baseURL) == true, let keyID = try? localTurnOffKey(),
              let status = try? await currentTurnOffStatus(at: client), !isSettingUpTurnOff, !isWorkingOnAlarm else { return }
        applyTurnOffStatus(status, keyID: keyID, route: client.route)
    }

    private func checkTurnOffKeyEpoch(_ epoch: UInt64) throws {
        guard epoch == turnOffKeyEpoch, !isRetired, !Task.isCancelled else { throw CancellationError() }
    }

    /// A failed read allows the signed path to retry. An outdated answer cannot change the key or the recovery hint.
    private func currentTurnOffStatus(at client: FlatdClient) async throws -> FlatdClient.TurnOffStatus? {
        let epoch = turnOffKeyEpoch
        let status = try? await client.turnOffStatus()
        try checkTurnOffKeyEpoch(epoch)
        return status
    }

    /// A setup code is kept by the form for this attempt only.
    func setupTurnOffKey(code: String) async -> AlarmTurnOffSetup? {
        guard !isRetired, activeRoute == .home else { return .homeRequired }
        guard !isSettingUpTurnOff, !isWorkingOnAlarm, let turnOffSigner, let pin else { return .failed }
        guard code.count == 8, AlarmTurnOffSetup.code(code) == code else { return .wrongCode }
        turnOffKeyEpoch &+= 1
        let epoch = turnOffKeyEpoch
        isSettingUpTurnOff = true
        defer { isSettingUpTurnOff = false }
        do {
            let client = try await readyClient()
            try checkTurnOffKeyEpoch(epoch)
            guard client.route == .home, turnOffSigner.allows(client.baseURL), activeRoute == .home else {
                return .homeRequired
            }
            let existing: Data?
            do {
                existing = try turnOffSigner.publicKey()
            } catch TurnOffKeyError.cancelled {
                return .cancelled
            } catch {
                guard confirmedTurnOffID == nil else { throw error }
                try turnOffSigner.delete()
                existing = nil
            }
            var spki = try existing ?? turnOffSigner.create()
            var keyID = TurnOffKeyID(spki: spki)
            // If a previous enrol reply was lost, verify before using up a new grant.
            if let status = try await currentTurnOffStatus(at: client), status.matches(keyID) {
                confirmTurnOffKey(keyID)
                return nil
            }
            guard activeRoute == .home else { return .homeRequired }
            let reason = String(localized: "Set up turning off the alarm from anywhere")
            let proof: Data
            do {
                proof = try await turnOffSigner.sign(
                    TurnOffChallenge.enrolmentSignedBytes(homePin: pin, keyID: keyID, code: code), reason: reason
                )
            } catch TurnOffKeyError.cancelled {
                return .cancelled
            } catch is CancellationError {
                return .cancelled
            } catch {
                try checkTurnOffKeyEpoch(epoch)
                guard existing != nil, confirmedTurnOffID == nil else { throw error }
                guard activeRoute == .home else { return .homeRequired }
                try turnOffSigner.delete()
                spki = try turnOffSigner.create()
                keyID = TurnOffKeyID(spki: spki)
                proof = try await turnOffSigner.sign(
                    TurnOffChallenge.enrolmentSignedBytes(homePin: pin, keyID: keyID, code: code), reason: reason
                )
            }
            try checkTurnOffKeyEpoch(epoch)
            guard activeRoute == .home else { return .homeRequired }
            do {
                let status = try await client.enrolTurnOffKey(code: code, spki: spki, proof: proof)
                guard status.matches(keyID) else { throw FlatdError.invalidAnswer }
            } catch FlatdClient.TurnOffEnrolmentError.wrongCode {
                return .wrongCode
            } catch FlatdClient.TurnOffEnrolmentError.homeRequired {
                return .homeRequired
            } catch FlatdClient.TurnOffEnrolmentError.failed {
                return .failed
            } catch {
                try checkTurnOffKeyEpoch(epoch)
                guard let status = try await currentTurnOffStatus(at: client), status.matches(keyID) else { throw error }
            }
            try checkTurnOffKeyEpoch(epoch)
            confirmTurnOffKey(keyID)
            return nil
        } catch TurnOffKeyError.cancelled {
            return .cancelled
        } catch is CancellationError {
            return .cancelled
        } catch {
            return Task.isCancelled || isRetired ? .cancelled : .failed
        }
    }

    private func turnOff(asked: FlatAlarm, keyID: TurnOffKeyID, signer: any AlarmTurnOffKey) async {
        defer {
            working.remove(Self.alarmCheckKey)
            // A home snapshot may have arrived during a remote status read, while reconciliation was busy.
            if !isRetired, turnOffNeedsSetup, turnOffKeyID != nil, activeRoute == .home {
                perform { [weak self] in
                    guard let self, let home = try? await readyClient() else { return }
                    await reconcileTurnOffKey(at: home)
                }
            }
        }
        guard let pin else { return }
        let epoch = turnOffKeyEpoch
        do {
            attempts: for attempt in 0..<2 {
                let issuing = try await readyClient()
                try checkTurnOffKeyEpoch(epoch)
                guard signer.allows(issuing.baseURL) else { throw FlatdError.invalidAnswer }
                let stamp = stamp(Self.alarmKey)
                let challengeAnswer: FlatdClient.TurnOffChallengeAnswer
                do {
                    challengeAnswer = try await issuing.turnOffChallenge(homePin: pin)
                } catch let error as FlatdError where issuing.route == .home && Self.canFallBackAfterChallenge(error) {
                    // This request could only issue a challenge. Flatd still decides whether token disarm is allowed.
                    try checkTurnOffKeyEpoch(epoch)
                    if await useHomeTurnOffFallback(asked) { return }
                    break
                }
                try checkTurnOffKeyEpoch(epoch)
                let challenge: TurnOffChallenge
                let issuedAlarm: FlatAlarm
                switch challengeAnswer {
                case let .issued(issued, alarm): (challenge, issuedAlarm) = (issued, alarm)
                case let .changed(alarm):
                    if !isRetired {
                        take(alarm, since: stamp)
                        offer = UndoOffer(message: AlarmWords.disarmHeld(.changed))
                    }
                    return
                }
                guard turnOffConsent(challenge, asked: asked) else {
                    if !isRetired { take(issuedAlarm, since: stamp) }
                    return
                }
                let body: Data
                do {
                    let signature = try await signer.sign(challenge.responseSignedBytes(keyID: keyID),
                                                          reason: AlarmWords.ownerCheckReason())
                    body = try challenge.response(keyID: keyID, rawSignature: signature)
                } catch TurnOffKeyError.cancelled {
                    return
                } catch is CancellationError {
                    return
                } catch {
                    try checkTurnOffKeyEpoch(epoch)
                    if issuing.route == .home, await useHomeTurnOffFallback(asked) { return }
                    throw error
                }
                // Reselect after the system prompt. The nonce can be used after switching routes.
                var receiving = try await readyClient()
                try checkTurnOffKeyEpoch(epoch)
                guard signer.allows(receiving.baseURL) else { throw FlatdError.invalidAnswer }
                guard turnOffConsent(challenge, asked: asked) else { return }
                let sentAt = self.stamp(Self.alarmKey)
                receiving.action = FlatdActionDispatch()
                let answer: FlatdClient.TurnOffAnswer
                do {
                    answer = try await receiving.signedTurnOff(body)
                } catch FlatdError.noAnswer {
                    guard !isRetired, !Task.isCancelled else { return }
                    offer = UndoOffer(message: String(localized: "No answer from the flat service. Check whether the alarm is off."))
                    retry()
                    return
                }
                switch answer {
                case let .done(alarm):
                    if !isRetired { take(alarm, since: sentAt) }
                    return
                case let .changed(alarm):
                    if !isRetired {
                        take(alarm, since: sentAt)
                        offer = UndoOffer(message: AlarmWords.disarmHeld(.changed))
                    }
                    return
                case .notVerified:
                    try checkTurnOffKeyEpoch(epoch)
                    let status = try await currentTurnOffStatus(at: receiving)
                    if let status, !status.matches(keyID) {
                        applyTurnOffStatus(status, keyID: keyID, route: receiving.route)
                        turnOffNeedsSetup = true
                        offer = UndoOffer(message: String(localized: "Set up again at home"))
                        return
                    }
                    if attempt == 1, status?.matches(keyID) == true, receiving.route == .home,
                       await useHomeTurnOffFallback(asked) { return }
                case let .rejected(status):
                    if receiving.route == .home, status == 400 || status == 403 || (500...599).contains(status),
                       await useHomeTurnOffFallback(asked) { return }
                    break attempts
                }
            }
        } catch is CancellationError {
            return
        } catch {}
        guard !isRetired, !Task.isCancelled else { return }
        offer = UndoOffer(message: String(localized: "Couldn't turn off. Try again."))
    }

    private func turnOffConsent(_ challenge: TurnOffChallenge, asked: FlatAlarm) -> Bool {
        guard !isRetired, !Task.isCancelled else { return false }
        guard let hold = AlarmDisarmHold.check(challenge: challenge, asked: asked, now: alarm, live: link == .live) else {
            return true
        }
        offer = UndoOffer(message: AlarmWords.disarmHeld(hold))
        return false
    }

    private func useHomeTurnOffFallback(_ asked: FlatAlarm) async -> Bool {
        guard !isRetired, !Task.isCancelled, activeRoute == .home else { return false }
        if let hold = disarmHold(asked) {
            offer = UndoOffer(message: AlarmWords.disarmHeld(hold))
        } else if asked.state == .exiting {
            sendDisarm(asked: nil)
        } else {
            await confirmAndSendDisarm(asked: asked)
        }
        return true
    }

    private static func canFallBackAfterChallenge(_ error: FlatdError) -> Bool {
        switch error {
        case .unknown, .unreachable, .noAnswer, .invalidAnswer,
             .failed(status: 403, message: _), .failed(status: 503, message: _): true
        default: false
        }
    }

    /// Renames a device in flatd, so every client shows the name (`DeviceNames`: an empty field or flatd's config name
    /// brings the config name back; the name it already has sends nothing). The new name shows quietly until flatd
    /// confirmed it; a refusal puts the old one back with a line (a flatd before v1.3 cannot rename).
    func rename(_ id: String, to text: String) {
        guard let device = device(id), !isRenaming(id), let change = DeviceNames.change(text, for: device) else {
            return
        }
        renaming[id] = DeviceNames.shown(change, for: device)
        let connection = connection
        let sent = send("label:" + id, affects: "label:" + id) { client in
            // The names kept as the request leaves: its answer is kept only over these (`takeName`).
            let kept = connection.devicesVersion
            return (try await client.rename(id, to: change.label), kept)
        } done: { answer, stamp in
            self.renaming[id] = nil
            self.takeName(answer.0, since: stamp, namesSince: answer.1)
        } failed: {
            self.renaming[id] = nil
        }
        if !sent { renaming[id] = nil }
    }

    /// flatd's name of one device read again, after a rename's answer met names kept since it was sent (`takeName`):
    /// in line behind that device's renames, taken as an answer is, quietly. A failure changes nothing: the names kept
    /// stay, and the stream's next snapshot brings flatd's.
    private func readNameAgain(_ id: String) {
        let connection = connection
        inLine("label:" + id) { [weak self] in
            guard let self, !isRetired, !Task.isCancelled, let client = try? await readyClient() else { return }
            let stamp = stamp("label:" + id)
            let kept = connection.devicesVersion
            guard let device = try? await client.device(id), !isRetired else { return }
            takeName(device, since: stamp, namesSince: kept, readsAgain: false)
        }
    }

    /// Whether a new name of this device is on its way: from sending until flatd answered, also once the stream
    /// confirmed the name (shown as done then). Renaming waits for the answer: a second name sent meanwhile would find
    /// the first request still holding its place and be dropped unseen (Codex's review of the renaming, finding 2).
    func isRenaming(_ id: String) -> Bool { renaming[id] != nil || working.contains("label:" + id) }

    /// A thermostat's target (contract v1.9): − and + send their last value only (`ThermostatRow` waits for the
    /// taps to stop), and a newer target replaces one still waiting for its turn, as flatd replaces a pending one. Shown
    /// as sending until flatd answered, then as its state says (`pending_target_c` until the thermostat reports it). A
    /// 504 here means flatd could not reach the gateway and sent nothing, so the line says that, not the switches'
    /// "didn't confirm".
    func setTarget(_ id: String, celsius: Double) {
        guard let thermostat = device(id), thermostat.isThermostat else { return }
        let range = thermostat.state.targetRange
        let celsius = min(range.upperBound, max(range.lowerBound, celsius))
        targetRequests += 1
        let request = targetRequests
        targetNewest[id] = request
        sendingTarget[id] = celsius
        targetAsked[id] = celsius
        targetNotTaken[id] = nil                         // a new target is the next change
        let isNewest: @MainActor () -> Bool = { [weak self] in self?.targetNewest[id] == request }
        let sent = send("target:" + id, affects: id, blocking: false, stillWanted: isNewest) { client in
            try await client.setTarget(id, celsius: celsius)
        } done: { device, stamp in
            self.take(device, since: stamp)
            guard isNewest() else { return }
            self.sendingTarget[id] = nil
            // The stream may have brought the thermostat's report (or another target) before this answer.
            if let state = self.device(id)?.state, !TargetNotTaken.stillAwaited(celsius, in: state) {
                self.targetAsked[id] = nil
            }
        } failed: {
            // Not sent (or not taken): nothing of this phone's is pending, so a pending target flatd clears now (a
            // replacement that couldn't reach the gateway clears the earlier one) says nothing about the thermostat.
            if isNewest() {
                self.sendingTarget[id] = nil
                self.targetAsked[id] = nil
            }
        } recover: { error, _, _ in
            if error == .deviceDidNotAnswer { self.offer = UndoOffer(message: ClimateWords.targetNotSent()) }
        }
        if !sent, isNewest() {
            sendingTarget[id] = nil
            targetAsked[id] = nil
        }
    }

    /// Places a movable sensor in one of its rooms, or nil for "not placed" (contract v1.9: nothing goes to the
    /// sensor). Shown as on its way until flatd answered; a refusal leaves the room as flatd has it, with the line.
    func place(_ id: String, inRoom room: String?) {
        guard let sensor = device(id), sensor.state.isMovable, placing[id] == nil,
              room.map(sensor.state.roomChoices.contains) ?? true else { return }
        placing[id] = .some(room)
        let sent = send("room:" + id, affects: id) { client in
            try await client.place(id, inRoom: room)
        } done: { device, stamp in
            self.placing[id] = nil
            self.take(device, since: stamp)
        } failed: {
            self.placing[id] = nil
        }
        if !sent { placing[id] = nil }
    }

    func runScene(_ id: String, title: String) {
        send("scene:" + id, affects: "scene:" + id) { client in
            try await client.runScene(id)
        } done: { failed, _ in
            self.offer = UndoOffer(message: [FlatWords.sceneDone(title), self.failureLine(failed)]
                .compactMap { $0 }.joined(separator: " "))
        }
    }

    func isWorking(_ key: String) -> Bool { working.contains(key) }

    /// The store's part ended under a command: it is dropped.
    private struct Retired: Error {}

    func presenceClient(mayStart: @escaping @Sendable () -> Bool) -> FlatdClient? {
        guard !isRetired, activeRoute == .home, let liveBase, let pairing = connection.pairing,
              pairing.id == pairingID, pairing.pin == pin else { return nil }
        return FlatdClient(pairing, at: liveBase.address, transport: transport)
            .gated(by: connection, mayStart: mayStart)
    }

    /// Commands and page fetches use the current stream's route, or choose one before sending any authenticated
    /// request. The saved pairing is reread so each client carries current credentials for that route.
    private func readyClient() async throws -> FlatdClient {
        try await readyRoute().client
    }

    private func readyRoute() async throws -> (client: FlatdClient, pairing: FlatdPairing) {
        guard !isRetired else { throw Retired() }
        let pairing: FlatdPairing
        let reading: FlatdConnection.Saved
        do { reading = try await readSavedPairing() }
        catch is Deadline.Expired { throw FlatdError.pairingUnreadable }
        try Task.checkCancellation()
        guard !isRetired else { throw Retired() }
        switch readPairing(reading) {
        case let .here(saved): pairing = saved
        case .unreadable: throw FlatdError.pairingUnreadable
        case .gone: throw Retired()
        }
        if link == .live, let liveBase {
            switch liveBase.route {
            case .home: return (gated(FlatdClient(pairing, at: liveBase.address, transport: transport)), pairing)
            case .remote:
                if let client = FlatdClient(remoteOf: pairing, transport: transport), client.baseURL == liveBase.address {
                    return (gated(client), pairing)
                }
            }
        }
        let selection = try await selectRoute(pairing)
        guard !isRetired else { throw Retired() }
        switch selection {
        case let .reached(client): return (gated(client), pairing)
        case .unreachable: throw FlatdError.unreachable
        case .remoteDenied: throw await unlockError()
        }
    }

    private func runCommand<T: Sendable>(_ work: (FlatdClient) async throws -> T) async throws -> T {
        let route = try await readyRoute()
        var client = route.client
        let dispatch = FlatdActionDispatch(reportsUnansweredWrite: false)
        client.action = dispatch
        do {
            return try await work(client)
        } catch let denied as FlatdGate.RemoteDenied {
            let outcome = FlatdOutcome<T>.resolve(.failure(denied), writeStarted: dispatch.writeStarted,
                                                  pairing: .same, cancelled: Task.isCancelled)
            let limit = Self.choiceLimit
            guard let home = try await routeReach.homeAfterDenial(outcome, pairing: route.pairing,
                                                                   deadline: Deadline(after: limit, clock: choiceClock),
                                                                   choiceLimit: limit) else {
                try Task.checkCancellation()
                throw denied
            }
            guard !isRetired else { throw Retired() }
            return try await work(gated(home))
        }
    }

    private func enqueueNameWrite<T: Sendable>(
        _ write: @escaping @Sendable (FlatdConnection, Hold) -> T,
        after: @escaping @MainActor (T) -> Void = { _ in }
    ) {
        let connection = connection
        let previous = nameWrite
        nameWrite = perform {
            await previous?.value
            while !Task.isCancelled {
                let outcome = await Deadline(after: .seconds(6)).blockingOutcome { hold in
                    write(connection, hold)
                }
                switch outcome.result {
                case let .success(result):
                    if !Task.isCancelled { after(result) }
                    return
                case let .failure(error):
                    // Keep the event queued through lock contention. An admitted write may still finish.
                    if !(error is Deadline.Expired) || outcome.committed { return }
                }
            }
        }
    }

    /// Runs a command as a task the store cancels when it retires.
    @discardableResult
    private func perform(_ work: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let token = UUID()
        let task = Task { [weak self] in
            await work()
            self?.tasks[token] = nil
        }
        tasks[token] = task
        return task
    }

    #if DEBUG
    func waitForCurrentCommands() async {
        let current = Array(tasks.values)
        for task in current { await task.value }
    }
    #endif

    /// Runs `work` once every command given for `thing` before it has ended (`lines`), as a task the store cancels
    /// when it retires. Its place in line is taken now, when the command is given, so commands for one thing reach
    /// flatd in the order they were given, whoever gave them.
    @discardableResult
    private func inLine(_ thing: String, _ work: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let previous = lines[thing]
        let task = perform { [weak self] in
            if let previous {
                #if DEBUG
                self?.onCommandPhase?(thing, .waiting)
                #endif
                await previous.value
            }
            #if DEBUG
            self?.onCommandPhase?(thing, .started)
            #endif
            await work()
        }
        lines[thing] = task
        return task
    }

    /// Runs a command: in line behind the earlier ones for what it `affects` (a device id, "mode:<id>", "scene:<id>",
    /// also what the answer shows, for `stamp`), one at a time per `key` (`blocking`: a second tap while one is on its
    /// way is not taken), the failure as a calm line, a refused key back to the connect card, a lost flatd as a reason
    /// to reconnect. Dropped, its answer too, once the store retired. `stillWanted` is asked when its turn comes and
    /// again just before it is sent (false: not sent, `failed` runs). After reporting a command error, `recover` can
    /// read current state with the same client and stamp while the command still holds its place in line.
    /// False when the command was not taken.
    @discardableResult
    private func send<Answer: Sendable>(_ key: String, affects: String, blocking: Bool = true,
                                        stillWanted: @escaping @MainActor () -> Bool = { true },
                                        finished: @escaping @MainActor () -> Void = {},
                                        _ work: @escaping @Sendable (FlatdClient) async throws -> Answer,
                                        done: @escaping @MainActor (Answer, Stamp) -> Void,
                                        failed: @escaping @MainActor () -> Void = {},
                                        recover: (@MainActor (FlatdError, FlatdClient, Stamp) async -> Void)? = nil) -> Bool {
        #if DEBUG && ARESTIA_GATE
        let timing = GateAction.current
        guard !isRetired, pairingID != nil else {
            timing?.ended(.notPaired)
            return false
        }
        if blocking, working.contains(key) {
            timing?.ended(.notPossible)
            return false
        }
        #else
        guard !isRetired, pairingID != nil else { return false }
        if blocking, working.contains(key) { return false }
        #endif
        working.insert(key)
        inLine(affects) { [weak self] in
            #if DEBUG && ARESTIA_GATE
            var outcome: GateOutcome?
            defer {
                if let outcome { timing?.resultReturned(outcome) }
                else { timing?.ended(.cancelled) }
            }
            #endif
            defer { finished() }
            guard let self else { return }
            defer { if !isRetired { working.remove(key) } }
            guard !isRetired, !Task.isCancelled else { return }
            guard stillWanted() else {
                failed()                                    // superseded before its turn: never sent
                return
            }
            var used: FlatdClient?
            var sentAt: Stamp?
            do {
                let (answer, stamp) = try await runCommand { client in
                    // A newer command can supersede this one while either route is being found.
                    guard stillWanted() else { throw Superseded() }
                    used = client
                    let stamp = stamp(affects)
                    sentAt = stamp
                    return (try await work(client), stamp)
                }
                guard !isRetired else { return }
                done(answer, stamp)
                #if DEBUG && ARESTIA_GATE
                outcome = .ok
                #endif
            } catch is Retired {
                return
            } catch is Superseded {
                failed()
            } catch {
                let reason = await requestError(error)
                guard !isRetired else { return }
                failed()
                if let reason { handle(reason, client: used) }
                if let reason, let used, let sentAt { await recover?(reason, used, sentAt) }
                #if DEBUG && ARESTIA_GATE
                outcome = reason.map { GateOutcome($0) } ?? GateOutcome(error)
                #endif
            }
        }
        return true
    }

    private struct Superseded: Error {}

    func requestError(_ error: Error) async -> FlatdError? {
        if error is FlatdGate.RemoteDenied { return await unlockError() }
        return error as? FlatdError
    }

    /// What a failed command does to the store: a refused key stops it (only while that key is the saved one: a fresh
    /// code may have brought another meanwhile), a lost flatd reconnects (only while the store follows flatd at all),
    /// the rest is a line.
    private func handle(_ error: FlatdError, client: FlatdClient?) {
        switch error {
        case .refused:
            guard let client, client.token == connection.token else { return }
            stop()
            link = .refused
        case .unreachable:
            offer = UndoOffer(message: error.message())
            if isUsing(client) { retry() }
        default:
            offer = UndoOffer(message: error.message())
        }
    }

    private func isUsing(_ client: FlatdClient?) -> Bool {
        guard let client, let liveBase, link == .live, loop != nil else { return false }
        return client.route == liveBase.route && client.baseURL == liveBase.address
    }

    // MARK: the 3D page (BRIDGE.md: bodies forwarded unchanged, one result each)

    func pageClient() async throws -> FlatdClient {
        guard pairingID != nil else { throw FlatdError.notPaired }
        do { return try await readyClient() }
        catch is Retired { throw FlatdError.notPaired }
    }

    /// A device command from the 3D page, in line behind that device's earlier commands (the page's and Home's alike):
    /// its place is taken when the page sends it, so two taps reach flatd in the order they were made (round 8). Its
    /// one result: nil once flatd took it (its state reaches the page through the listeners), else the bridge's error.
    /// A second level change while one is pending gets the same refusal as flatd's busy response.
    func pageRequest(_ id: String, body: Data) -> Task<FlatdError?, Never> {
        let levelKey = FlatdClient.isLevelCommand(body) ? "level:" + id : nil
        if let levelKey {
            guard !isRetired, working.insert(levelKey).inserted else { return Task { .notPossible } }
        }
        return pageCommand(id) { [weak self] in
            guard let self else { return .notPossible }
            defer { if let levelKey { working.remove(levelKey) } }
            return await sendPageRequest(id, body: body)
        }
    }

    /// A mode change from the 3D page, in line behind the mode's earlier changes.
    func pageMode(_ id: String, body: Data) -> Task<FlatdError?, Never> {
        pageCommand("mode:" + id) { [weak self] in
            guard let self else { return .notPossible }
            return await sendPageMode(id, body: body)
        }
    }

    /// One page command's result, written when its turn in line ran.
    @MainActor private final class PageResult {
        var error: FlatdError? = .notPossible
    }

    /// Runs a page's command in line for `thing` (`inLine`, its place taken now) and hands back its one result
    /// (`.notPossible` once the store retired).
    private func pageCommand(_ thing: String, _ work: @escaping @MainActor () async -> FlatdError?)
        -> Task<FlatdError?, Never> {
        guard !isRetired else { return Task { .notPossible } }
        let result = PageResult()
        let turn = inLine(thing) { result.error = await work() }
        return Task {
            await turn.value
            return result.error
        }
    }

    private func sendPageRequest(_ id: String, body: Data) async -> FlatdError? {
        var used: FlatdClient?
        do {
            let (device, stamp) = try await runCommand { client in
                used = client
                let stamp = stamp(id)
                return (try await client.send(body: body, to: id), stamp)
            }
            guard !isRetired else { return .notPossible }
            take(device, since: stamp)
            return nil
        } catch {
            return await pageFailure(error, client: used)
        }
    }

    private func sendPageMode(_ id: String, body: Data) async -> FlatdError? {
        var used: FlatdClient?
        do {
            let ((mode, failed), stamp) = try await runCommand { client in
                used = client
                let stamp = stamp("mode:" + id)
                return (try await client.setMode(id, body: body), stamp)
            }
            guard !isRetired else { return .notPossible }
            take(mode, since: stamp)
            if let pairingID, failed.isEmpty { clearTrouble(mode: id, pairing: pairingID, active: mode.active) }
            if let line = failureLine(failed) { offer = UndoOffer(message: line) }
            return nil
        } catch {
            return await pageFailure(error, client: used)
        }
    }

    /// A page's failed command: the bridge's error, and the store's reaction while it has not retired.
    private func pageFailure(_ error: Error, client: FlatdClient?) async -> FlatdError {
        let reason = await requestError(error)
        if error is Retired || isRetired { return .notPossible }
        let error = reason ?? .unreachable
        if error == .refused {
            handle(.refused, client: client)
        } else if error == .unreachable, isUsing(client) {
            retry()
        }
        return error
    }
}

/// The app's state for the one flat it is paired with (one flat per install, docs/ARESTIA-APP.md): the store for the
/// saved pairing, built anew whenever that changes (Forget, a first pairing). An old store is retired and released,
/// never reused, so nothing it started or still hears lands anywhere; the screens are built anew with the new store.
@MainActor @Observable
final class FlatSession {
    private struct WeakSession {
        weak var session: FlatSession?
    }

    private static var current: [ObjectIdentifier: WeakSession] = [:]

    /// The store for the saved pairing (one without a pairing shows the connect screen); nil while the Keychain could
    /// not be read yet.
    private(set) var store: FlatStore?
    /// Counts the stores made: the screens' identity, so a new store gets new screens (and a new 3D page).
    private(set) var generation = 0
    let connection: FlatdConnection
    /// The 3D page kept on the phone (`ViewerPageCache`): removed with Forget, and again whenever no pairing is saved.
    private let viewerCache: ViewerPageCache
    private let makeStore: @MainActor (FlatdPairing?, @escaping @MainActor () -> Void) -> FlatStore
    private let reloadControls: @MainActor () -> Void
    private var reading: Task<Void, Never>?
    private var readFailures = 0
    private var hasEnded = false
    private static let log = Logger(subsystem: "de.ares-empire.arestia", category: "session")

    /// `makeStore`: the store for a pairing (nil: none) and what it calls when the saved pairing is no longer its own.
    init(connection: FlatdConnection, viewerCache: ViewerPageCache = .live,
         reloadControls: @escaping @MainActor () -> Void = { ArestiaControlKind.reloadAll() },
         makeStore: (@MainActor (FlatdPairing?, @escaping @MainActor () -> Void) -> FlatStore)? = nil) {
        self.connection = connection
        self.viewerCache = viewerCache
        self.reloadControls = reloadControls
        self.makeStore = makeStore ?? { pairing, changed in
            #if DEBUG && targetEnvironment(simulator)
            let arguments = ProcessInfo.processInfo.arguments
            if arguments.contains("-fakeTurnOffSigner"), pairing?.baseURL.host() == "127.0.0.1" {
                let remote = arguments.contains("-fakeTurnOffRemote") && pairing?.remote?.url.host() == "127.0.0.1"
                return FlatStore(pairing: pairing, connection: connection, rediscover: { [] },
                                 paths: {
                                     AsyncStream { stream in
                                         stream.yield(FlatNetworkPath(wifi: !remote))
                                         stream.finish()
                                     }
                                 },
                                 marker: remote ? RemoteMarker(read: { true }) : .live,
                                 pairingChanged: changed)
            }
            #endif
            return FlatStore(pairing: pairing, connection: connection, pairingChanged: changed)
        }
        load()
    }

    /// Register the session the root actually presents. SwiftUI can construct unused initial State values.
    func activate() {
        hasEnded = false
        Self.current = Self.current.filter { $0.value.session != nil }
        Self.current[ObjectIdentifier(connection.lock)] = WeakSession(session: self)
    }

    /// An admitted update can finish after the root that began it has disappeared.
    fileprivate static func completeRenewal(from store: FlatStore, found: FlatStore.Found) -> Bool {
        guard let session = current[ObjectIdentifier(store.connection.lock)]?.session else { return false }
        if let currentStore = session.store, currentStore.pairingID == store.pairingID {
            currentStore.applyRenewal(found)
        }
        session.reloadControls()
        return true
    }

    /// Reads the saved pairing and makes sure the store is for it: kept when it already is, else a new one. While the
    /// Keychain cannot be read, there is no store and it is read again with growing pauses (never taken as no pairing).
    func load() {
        reading?.cancel()
        reading = nil
        switch connection.saved {
        case .unreadable:
            store?.retire()
            store = nil
            readFailures += 1
            Self.log.error("the pairing could not be read; trying again")
            let pause = FlatStore.pause(after: readFailures)
            reading = Task { [weak self] in
                try? await Task.sleep(for: pause)
                guard !Task.isCancelled else { return }
                self?.load()
            }
        case let .paired(pairing):
            RemoteEnrollment.stop(for: connection, except: pairing.id)
            readFailures = 0
            if let store, !store.isRetired, store.pairingID == pairing.id { return }
            replace(with: pairing)
        case .none, .invalid:
            RemoteEnrollment.stop(for: connection, except: nil)
            readFailures = 0
            // No pairing for certain: a page kept for one is no one's. Forget queues its removal, which never runs
            // when the app ends first, so it is tried again here, at every launch without a pairing (Codex's review of
            // the 3D page, finding 4). Never while the Keychain cannot be read: the pairing may well be there.
            viewerCache.removeAll()
            if let store, !store.isRetired, store.pairingID == nil { return }
            replace(with: nil)
        }
    }

    /// This session is done (the app's root was built anew, as after a language switch): its store retires, so no
    /// work of it goes on next to the new session's.
    func end() {
        hasEnded = true
        let key = ObjectIdentifier(connection.lock)
        if Self.current[key]?.session === self { Self.current.removeValue(forKey: key) }
        reading?.cancel()
        reading = nil
        store?.retire()
    }

    private func replace(with pairing: FlatdPairing?) {
        store?.retire()
        generation += 1
        store = makeStore(pairing) { [weak self] in self?.load() }
    }

    weak var presence: PresenceController?

    /// Settings → Forget this flat: the pairing and everything kept for it go (`FlatdConnection.forget`), the store
    /// retires (its work cancelled, its stream and 3D page gone) and a new one without a pairing takes its place; the
    /// controls read again. A choice made in a Shortcut or a control before acts on nothing afterwards (`SavedDevice`).
    /// False, and nothing changed, when the Keychain kept the item. A request with the old key starts only while the
    /// pairing is saved, under the same lock used for deletion.
    private(set) var isForgetting = false

    func forget(deadline: Deadline = Deadline(after: .seconds(3600))) async -> Bool {
        guard !isForgetting else { return false }
        isForgetting = true
        let forgottenStore = store
        defer { isForgetting = false }
        do {
            let cleanup = presence?.beginForget(pairing: forgottenStore?.pairingID)
            try await connection.forgetSavedPairing(deadline: deadline) { cleanup?.finish() }
            presence?.endForget(success: true)
        } catch {
            presence?.endForget(success: false)
            Self.log.error("the pairing could not be forgotten")
            return false
        }
        let current = Self.current[ObjectIdentifier(connection.lock)]?.session
        forgottenStore?.forgetTurnOffKey()
        let recipient = current ?? (hasEnded ? nil : self)
        if recipient !== self { store?.retire() }
        let owner = recipient ?? self
        owner.viewerCache.removeAll()
        recipient?.load()
        owner.reloadControls()
        return true
    }
}
