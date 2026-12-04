#if ARESTIA_UNIT_TESTS
import Foundation
import OSLog
import Testing
import WebKit
@testable import Arestia

@Suite(.serialized)
struct RouteTLSTests {
    private struct Arrival: Decodable {
        let event: String
        let method: String?
        let path: String?
        let authorized: Bool?
    }

    @MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["ARESTIA_ARRIVALS"] != nil))
    func uncachedColdLaunchAwayLoadsThePage() async throws {
        let environment = ProcessInfo.processInfo.environment
        let home = try #require(PairingCode.parse(environment["ARESTIA_HOME_FLATD"] ?? ""))
        let away = try #require(PairingCode.parse(environment["ARESTIA_REMOTE_FLATD"] ?? ""))
        let port = try #require(away.baseURL?.port)
        let host = "listener.home.example.net"
        let connection = Flat.connection(linked: false)
        var pairing = FlatdPairing(baseURL: URL(string: "https://127.0.0.1:0")!, token: home.token, pin: home.pin)
        let listener = RemoteListener.parse(url: "https://\(host):\(port)", pin: away.pin.hex, homePin: home.pin)
        pairing.remote = try #require(listener)
        try connection.save(pairing)
        let store = FlatStore(pairing: pairing, connection: connection, rediscover: { [] },
                              marker: RemoteMarker(read: { true }), reloadControl: { _ in })
        let cache = ViewerPageCache(folder: Flat.nameFile().url.deletingLastPathComponent().appending(path: "viewer"))
        #expect(await cache.page(pairing: pairing.id, pin: home.pin) == nil)
        let page = FlatPage()
        let coordinator = FlatWebView.Coordinator(store: store, page: page, cache: cache)
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.add(coordinator, name: "flat3d")
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = coordinator
        coordinator.webView = webView
        defer {
            webView.configuration.userContentController.removeScriptMessageHandler(forName: "flat3d")
            coordinator.retire()
            cache.removeAll()
        }

        let logFrom = Date.now
        let loadStarted = ContinuousClock.now
        await FlatdTransport.$loopbackFixtureHost.withValue(host) {
            coordinator.load()
            #expect(await eventually({ page.isReady || page.problem != nil }, timeout: .seconds(20)))
        }
        let settled = loadStarted.duration(to: .now)
        // GitHub's runs fail here now and then (2026-12-03 and 12-04; never on this Mac, also not under load), and
        // their summary prints only a failure's first line: it names the problem, when it came and the step that
        // ended the load.
        if let problem = page.problem {
            Issue.record("3D page problem after \(settled): \(problem) | \(Self.viewerLog(since: logFrom))")
        }
        #expect(page.isReady, "not ready after \(settled) | \(Self.viewerLog(since: logFrom))")
        #expect(await cache.page(pairing: pairing.id, pin: home.pin) != nil)
        #expect(store.liveBase == nil)
    }

    /// The app's own 3D page log lines since `date` (this process; the reasons are logged as public).
    private static func viewerLog(since date: Date) -> String {
        guard let store = try? OSLogStore(scope: .currentProcessIdentifier),
              let entries = try? store.getEntries(
                at: store.position(date: date),
                matching: NSPredicate(format: "subsystem == %@ AND category == %@", "de.ares-empire.arestia", "viewer"))
        else { return "the log could not be read" }
        let lines = entries.compactMap { ($0 as? OSLogEntryLog)?.composedMessage }
        return lines.isEmpty ? "no 3D page log lines" : lines.joined(separator: "; ")
    }

    @MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["ARESTIA_ARRIVALS"] != nil))
    func routePinsRejectOppositeKeyBeforeAnyRequest() async throws {
        let environment = ProcessInfo.processInfo.environment
        let h = try #require(PairingCode.parse(environment["ARESTIA_HOME_FLATD"] ?? ""))
        let a = try #require(PairingCode.parse(environment["ARESTIA_REMOTE_FLATD"] ?? ""))
        let homeURL = try #require(h.baseURL)
        let aLoopback = try #require(a.baseURL)
        let directory = URL(filePath: try #require(environment["ARESTIA_ARRIVALS"]))
        #expect(h.pin != a.pin)
        let connection = Flat.connection(linked: false)
        let initial = FlatdPairing(baseURL: homeURL, token: h.token, pin: h.pin)
        try connection.save(initial)
        // Enrollment from the home fake. A slow CI runner can drop one attempt at its caps (a known liveness limit:
        // the next snapshot retries); signal again, at most three times, as the next snapshot would.
        for _ in 0..<3 {
            await RemoteEnrollment.signal(snapshot: initial, at: homeURL, connection: connection).value
            if (try? connection.current())?.remote != nil { break }
        }
        let paired = try connection.current()
        let enrolled = try #require(paired.remote)
        try #require(enrolled.pin == a.pin && enrolled.url.port == aLoopback.port)
        let fixtureHost = try #require(enrolled.url.host())
        let positiveRemote = try #require(FlatdClient(remoteOf: paired)).gated(by: connection, marker: RemoteMarker(read: { true }))
        let devices = try await FlatdTransport.$loopbackFixtureHost.withValue(fixtureHost) {
            try await positiveRemote.devices()
        }
        #expect(!devices.isEmpty)

        func arrivals(_ listener: String) throws -> [Arrival] {
            let data = try String(contentsOf: directory.appending(path: listener + ".arrivals"), encoding: .utf8)
            return try data.split(separator: "\n").map { try JSONDecoder().decode(Arrival.self, from: Data($0.utf8)) }
        }
        let beforeA = try arrivals("remote")
        let beforeH = try arrivals("home")
        #expect(beforeA.contains { $0.method == "GET" && $0.path == "/api/devices" && $0.authorized == true })
        #expect(beforeH.contains { $0.method == "GET" && $0.path == "/api/remote" && $0.authorized == true })

        // The home route tries an address that serves the remote key.
        var wrong = paired
        wrong.baseURL = aLoopback
        let wrongHome = FlatdClient(wrong).gated(by: connection)
        await #expect(throws: FlatdError.unreachable) { try await wrongHome.devices() }
        try #require(await eventually {
            (try? arrivals("remote").dropFirst(beforeA.count).contains { $0.event == "tls_failed" }) == true
        })
        let afterWrongHome = try arrivals("remote").count

        // The only Bonjour candidate is the genuine remote listener. A locked action cannot use either route.
        var offline = paired
        offline.baseURL = URL(string: "https://127.0.0.1:0")!
        try connection.save(offline)
        let reach = FlatdReach(connection: connection, rediscover: { [aLoopback] }, path: { .localPossible },
                               marker: RemoteMarker(read: { false }), needsPasscode: { false })
        await #expect(throws: FlatdError.awayNeedsUnlock(needsPasscode: false)) {
            try await reach.run { try await $0.devices() }
        }

        let remoteURL = try #require(paired.remote?.url)
        var wrongPort = try #require(URLComponents(url: remoteURL, resolvingAgainstBaseURL: false))
        wrongPort.port = homeURL.port
        let wrongListener = try #require(RemoteListener.parse(url: wrongPort.string, pin: a.pin.hex, homePin: h.pin))
        offline.remote = wrongListener
        try connection.save(offline)
        let wrongRemote = try #require(FlatdClient(remoteOf: offline)).gated(by: connection, marker: RemoteMarker(read: { true }))
        await FlatdTransport.$loopbackFixtureHost.withValue(fixtureHost) {
            await #expect(throws: FlatdError.unreachable) { try await wrongRemote.devices() }
        }

        try #require(await eventually {
            let rejectedA = (try? arrivals("remote").dropFirst(afterWrongHome).contains { $0.event == "tls_failed" }) ?? false
            let rejectedH = (try? arrivals("home").dropFirst(beforeH.count).contains { $0.event == "tls_failed" }) ?? false
            return rejectedA && rejectedH
        })
        let newA = try arrivals("remote").dropFirst(beforeA.count)
        let newH = try arrivals("home").dropFirst(beforeH.count)
        #expect(newA.filter { $0.event == "tls_accept" }.count >= 2)
        #expect(newH.contains { $0.event == "tls_accept" })
        #expect(newA.allSatisfy { $0.event != "request" })
        #expect(newH.allSatisfy { $0.event != "request" })
    }
}
#endif
