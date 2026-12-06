import Foundation
import Network
import os

/// Finding flatd on the home network: it advertises its HTTPS listener over Bonjour as `_flatd._tcp`, so the app needs
/// no address. iOS asks once for the local network ("Arestia would like to find devices on your local network").
///
/// Bonjour is only a hint. Anyone on the Wi-Fi can advertise `_flatd._tcp` under any name, so what it finds are
/// *candidates*: an address counts as flatd's only once the server there proved the pinned key (`FlatdPin`). That is
/// also why no name is remembered: flatd is found again under whatever name it has, on whatever machine.
nonisolated struct FlatdBonjour: Sendable {
    static let type = "_flatd._tcp"
    static let domain = "local."
    static let log = Logger(subsystem: "de.ares-empire.arestia", category: "bonjour")

    var browse: @Sendable () async -> [String] = { await serviceNames(within: .seconds(2)) }
    var resolve: @Sendable (String) async -> URL? = { await resolve(name: $0) }

    /// Each service is probed as soon as its address resolves. A winning probe cancels the other resolutions.
    func firstReachable<T: Sendable>(_ probe: @escaping @Sendable (URL) async -> T?) async -> T? {
        let names = await browse().shuffled().prefix(Self.maxCandidates)
        return await HomeRoute.first(names.map { name in
            { @Sendable in
                guard let url = await resolve(name), HomeRoute.admission?.isOpen == true,
                      !Task.isCancelled else { return nil }
                return await probe(url)
            }
        })
    }

    /// Every address a `_flatd._tcp` service is advertised at right now, in no particular order: the services seen
    /// within `browse` (none seen: empty), each resolved. Candidates only, see above.
    static func candidates(browse: Duration = .seconds(2)) async -> [URL] {
        // Anyone on the Wi-Fi can advertise any number of services: a handful is looked at, never all of them.
        // Which handful changes from one look to the next, so no set of forged names can keep the real one out.
        let names = await serviceNames(within: browse).shuffled().prefix(maxCandidates)
        return await withTaskGroup(of: URL?.self) { group in
            for name in names { group.addTask { await resolve(name: name) } }
            var found: [URL] = []
            for await url in group {
                if let url, !found.contains(url) { found.append(url) }
            }
            return found
        }
    }

    /// How many advertised services are resolved and tried at most (a home has one flatd, two during a move).
    static let maxCandidates = 8

    /// The names of the services advertised now. Ends early once some were seen and nothing new came for a moment.
    static func serviceNames(within limit: Duration) async -> [String] {
        let browser = NWBrowser(for: .bonjour(type: type, domain: domain), using: .tcp)
        let names = OSAllocatedUnfairLock<Set<String>>(initialState: [])
        browser.browseResultsChangedHandler = { results, _ in
            let found = results.compactMap { result -> String? in
                if case let .service(name, _, _, _) = result.endpoint { name } else { nil }
            }
            names.withLock { $0 = Set(found) }
        }
        browser.start(queue: .global(qos: .userInitiated))
        defer { browser.cancel() }
        let clock = ContinuousClock(), end = clock.now + limit
        var seen = 0
        while clock.now < end, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(300))
            let count = names.withLock { $0.count }
            if count > 0, count == seen { break }
            seen = count
        }
        return names.withLock { $0.sorted() }
    }

    /// The address of the service with this name, `https://<IPv4>:<port>`, or nil when it does not answer in time.
    /// IPv4 only: an IPv6 link-local address needs its interface in the URL, which URLSession and WebKit read poorly.
    static func resolve(name: String, timeout: Duration = .seconds(4)) async -> URL? {
        #if DEBUG && ARESTIA_GATE
        let timeout = FlatdRequestTimeout.duration
        #endif
        let parameters = NWParameters.tcp
        if let ip = parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options { ip.version = .v4 }
        let connection = NWConnection(to: .service(name: name, type: type, domain: domain, interface: nil),
                                      using: parameters)
        let (addresses, result) = AsyncStream<URL>.makeStream(bufferingPolicy: .bufferingNewest(1))
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready:
                if let url = connection.currentPath?.remoteEndpoint.flatMap(serviceURL) {
                    result.yield(url)
                }
                result.finish()
            case .failed, .cancelled:
                result.finish()
            case .waiting:
                log.notice("Bonjour resolution is waiting")
            default:
                break
            }
        }
        connection.start(queue: .global(qos: .userInitiated))
        defer {
            connection.stateUpdateHandler = nil
            connection.cancel()
            result.finish()
        }
        return try? await Deadline(after: timeout).run { () -> URL? in
            for await address in addresses { return address }
            return nil
        }
    }

    /// `https://192.168.1.20:8788` from a resolved endpoint.
    static func serviceURL(_ endpoint: NWEndpoint) -> URL? {
        guard case let .hostPort(host, port) = endpoint else { return nil }
        let address: String
        switch host {
        case let .ipv4(ip):
            address = ip.rawValue.map(String.init).joined(separator: ".")
        case let .name(name, _):
            address = name
        default:
            return nil
        }
        return URL(string: "https://\(address):\(port.rawValue)")
    }
}

/// Selects a route for an intent or control, then runs the action once through the selected client.
nonisolated struct FlatdReach: Sendable {
    let connection: FlatdConnection
    var transport: FlatdTransportOverride?
    var rediscover: (@Sendable () async -> [URL])?
    var path: (@Sendable () async -> HomeRoute.Path)?
    var marker: RemoteMarker = .live
    var needsPasscode: @Sendable () -> Bool = RemoteUnlock.needsPasscode
    var bonjour = FlatdBonjour()

    #if DEBUG && ARESTIA_GATE
    static let isGateBuild = true
    #else
    static let isGateBuild = false
    #endif
    var allowsCellularHomeOnlyPairing = Self.isGateBuild

    @TaskLocal static var intentBudget: Deadline?

    static func intentDeadline() -> Deadline {
        #if DEBUG && ARESTIA_GATE
        // Leave room for the 120-second request measurements in the gate build.
        Deadline(after: .seconds(600))
        #else
        Deadline(after: .seconds(15))
        #endif
    }

    func run<T: Sendable>(deadline: Deadline = intentBudget ?? intentDeadline(),
                          _ work: @Sendable (FlatdClient) async throws -> T) async throws -> T {
        let pairing: FlatdPairing
        do { pairing = try await deadline.blocking { _ in try connection.current() } }
        catch is Deadline.Expired { throw FlatdError.unreachable }
        try Task.checkCancellation()

        let dispatch = FlatdActionDispatch()
        func execute(_ selected: FlatdClient) async -> FlatdOutcome<T> {
            var selected = selected.gated(by: connection, marker: marker)
            selected.deadline = deadline
            selected.action = dispatch
            let client = selected
            let result: Result<T, Error>
            do { result = .success(try await work(client)) }
            catch { result = .failure(error) }
            if Task.isCancelled { return .finish(.failure(CancellationError())) }
            let postflight = await deadline.bestEffort(default: FlatdOutcome<T>.PairingCheck.unknown) { _ in
                switch connection.saved {
                case let .paired(saved): return saved.id == pairing.id ? .same : .gone
                case .none, .invalid: return .gone
                case .unreadable: return .unknown
                }
            }
            let outcome = FlatdOutcome.resolve(result, writeStarted: dispatch.writeStarted,
                                               pairing: postflight, cancelled: Task.isCancelled)
            if case .finish(.success) = outcome, client.route == .home, client.baseURL != pairing.baseURL {
                _ = await deadline.bestEffort(default: false) { hold in
                    try connection.move(pairing, to: client, hold: hold)
                }
            }
            return outcome
        }

        func unlockError() async throws -> FlatdError {
            let passcode = await deadline.bestEffort(default: false) { _ in needsPasscode() }
            try Task.checkCancellation()
            return .awayNeedsUnlock(needsPasscode: passcode)
        }

        let selection = try await select(pairing, deadline: deadline, homeOnly: false, remoteOnlyChoiceLimit: .seconds(7))
        try Task.checkCancellation()
        let client: FlatdClient
        switch selection {
        case .remoteDenied: throw try await unlockError()
        case .unreachable: throw FlatdError.unreachable
        case let .reached(selected): client = selected
        }

        var outcome = await execute(client)
        try Task.checkCancellation()
        if let home = try await homeAfterDenial(outcome, pairing: pairing, deadline: deadline) {
            outcome = await execute(home)
        }
        try Task.checkCancellation()
        switch outcome {
        case let .finish(result): return try result.get()
        case .retryHome, .needsUnlock: throw try await unlockError()
        }
    }

    /// Only a marker refusal before any write started can take this second choice.
    func homeAfterDenial<T>(_ outcome: FlatdOutcome<T>, pairing: FlatdPairing, deadline: Deadline,
                            choiceLimit: Duration = .seconds(5)) async throws -> FlatdClient? {
        guard case .retryHome = outcome else { return nil }
        let home = try await select(pairing, deadline: deadline, homeOnly: true, choiceLimit: choiceLimit)
        try Task.checkCancellation()
        if case let .reached(client) = home { return client }
        return nil
    }

    func select(_ pairing: FlatdPairing, deadline: Deadline, homeOnly: Bool,
                choiceLimit: Duration = .seconds(5), remoteOnlyChoiceLimit: Duration? = nil) async throws
        -> HomeRoute.Selection<FlatdClient> {
        let remote = FlatdClient(remoteOf: pairing, transport: transport)
        let remoteProbe: (@Sendable (Deadline) async -> FlatdClient?)? = remote.map { client in
            { @Sendable cap in await Self.probe(client, within: cap, deadline: deadline) }
        }
        let home: @Sendable (Deadline) async -> FlatdClient? = { cap in
            await Self.probe(FlatdClient(pairing, transport: transport), within: cap, deadline: deadline)
        }
        let discovery: @Sendable (Deadline) async -> FlatdClient? = { cap in
            if let rediscover {
                let candidates = await rediscover().filter { $0 != pairing.baseURL }
                return await Self.find(pairing, among: candidates, transport: transport, within: cap, deadline: deadline)
            }
            return await bonjour.firstReachable { url in
                guard url != pairing.baseURL, url.scheme == "https" else { return nil }
                let client = FlatdClient(pairing, at: url, transport: transport)
                return await Self.probe(client, within: cap, deadline: deadline)
            }
        }
        let readPath: @Sendable () async -> HomeRoute.Path = {
            // The timing probe can be entered as a home pairing and reached over cellular.
            if allowsCellularHomeOnlyPairing, remote == nil { return .unknown }
            if let path { return await path() }
            #if DEBUG
            if transport != nil { return .unknown }
            #endif
            return await HomeRoute.currentPath()
        }
        let selection = try await HomeRoute.select(deadline: deadline, choiceLimit: choiceLimit,
                                                   remoteOnlyChoiceLimit: remoteOnlyChoiceLimit, homeOnly: homeOnly, path: readPath,
                                                   home: home, discover: discovery, remote: remoteProbe,
                                                   allowsRemote: marker.read)
        #if ARESTIA_UNIT_TESTS
        if let trace = RouteChoiceTrace.current {
            switch selection {
            case let .reached(client): trace.record("selected \(RouteChoiceTrace.endpoint(client.baseURL))")
            case .unreachable: trace.record("unreachable")
            case .remoteDenied: trace.record("remote denied")
            }
        }
        #endif
        return selection
    }

    private static func probe(_ client: FlatdClient, within cap: Deadline?, deadline: Deadline?) async -> FlatdClient? {
        var client = client
        client.deadline = deadline
        #if ARESTIA_UNIT_TESTS
        if let trace = RouteChoiceTrace.current {
            let endpoint = RouteChoiceTrace.endpoint(client.baseURL)
            trace.record("probe started \(endpoint)")
            do {
                try await client.verify(within: cap)
                trace.record("probe passed \(endpoint)")
                return client
            } catch {
                trace.record("probe failed \(endpoint) \(RouteChoiceTrace.error(error))")
                return nil
            }
        }
        #endif
        return (try? await client.verify(within: cap)) != nil ? client : nil
    }

    /// A candidate address where flatd answers (its key proved, by the transport). The candidates are asked side by
    /// side and the first that answers wins, so addresses that answer slowly or not at all (forged Bonjour records)
    /// cannot use up the time before the real one is asked.
    static func find(_ pairing: FlatdPairing, among candidates: [URL],
                     transport: FlatdTransportOverride?, within cap: Deadline? = nil,
                     deadline: Deadline? = nil) async -> FlatdClient? {
        await find(among: candidates, within: cap, deadline: deadline) {
            FlatdClient(pairing, at: $0, transport: transport)
        }
    }

    static func find(among candidates: [URL], within cap: Deadline? = nil, deadline: Deadline? = nil,
                     client: @escaping @Sendable (URL) -> FlatdClient) async -> FlatdClient? {
        let urls = candidates.prefix(FlatdBonjour.maxCandidates).filter { $0.scheme == "https" }
        return await HomeRoute.first(urls.map { url in
            { @Sendable in await probe(client(url), within: cap, deadline: deadline) }
        })
    }
}

nonisolated enum FlatdOutcome<Value: Sendable>: Sendable {
    enum PairingCheck: Sendable { case same, gone, unknown }

    case finish(Result<Value, Error>)
    case retryHome
    case needsUnlock

    static func resolve(_ result: Result<Value, Error>, writeStarted: Bool,
                        pairing: PairingCheck, cancelled: Bool) -> Self {
        if cancelled { return .finish(.failure(CancellationError())) }
        if pairing == .gone { return .finish(.failure(FlatdError.notPaired)) }
        if case let .failure(error) = result, error is FlatdGate.RemoteDenied {
            return writeStarted ? .needsUnlock : .retryHome
        }
        if writeStarted || pairing == .same { return .finish(result) }
        if case .failure = result { return .finish(result) }
        return .finish(.failure(FlatdError.unreachable))
    }
}
