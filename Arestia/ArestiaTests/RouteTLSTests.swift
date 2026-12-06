#if ARESTIA_UNIT_TESTS
import Foundation
import os
import OSLog
import Testing
import WebKit
@testable import Arestia

@Suite(.serialized)
struct RouteTLSTests {
    private nonisolated struct Arrival: Decodable {
        let event: String
        let method: String?
        let path: String?
        let authorized: Bool?

        var summary: String {
            switch event {
            case "tls_accept": "TCP accepted"
            case "tls_failed": "TLS failed"
            case "request": "TLS passed, \(method ?? "?") \(path ?? "?")"
            default: event
            }
        }
    }

    /// The fixture writes ordered events without timestamps. Record when each line first becomes visible.
    private nonisolated final class ArrivalLog: Sendable {
        private let file: URL
        private let trace: RouteChoiceTrace
        private let baseline: Int
        private let seen = OSAllocatedUnfairLock(initialState: [String]())

        init(_ file: URL, trace: RouteChoiceTrace) {
            self.file = file
            self.trace = trace
            baseline = RouteTLSTests.arrivals(file).count
        }

        func watch() -> Task<Void, Never> {
            Task.detached(priority: .utility) {
                while !Task.isCancelled {
                    self.sample()
                    do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
                }
            }
        }

        private func sample() {
            // Read the file outside the lock; the lock only orders the appends, and the time is taken inside it so
            // the times never go backwards.
            let all = RouteTLSTests.arrivals(file)
            seen.withLock { events in
                let new = all.dropFirst(baseline + events.count)
                let observed = trace.milliseconds()
                events.append(contentsOf: new.map { "+\(observed)ms \($0.summary)" })
            }
        }

        var lines: [String] {
            sample()
            return seen.withLock { $0 }
        }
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

        let remoteArrivals = URL(filePath: try #require(environment["ARESTIA_ARRIVALS"])).appending(path: "remote.arrivals")
        let trace = RouteChoiceTrace()
        let remoteLog = ArrivalLog(remoteArrivals, trace: trace)
        let watchRemote = remoteLog.watch()
        defer { watchRemote.cancel() }
        let logFrom = Date.now
        var loadStarted = ContinuousClock.now
        var firstTry: String?
        await RouteChoiceTrace.$current.withValue(trace) {
            await FlatdTransport.$loopbackFixtureHost.withValue(host) {
                coordinator.load()
                // Allow the app's own ready limit to report a problem even after a slow first WebKit start.
                _ = await eventually({ page.isReady || page.problem != nil },
                                     timeout: FlatWebView.Coordinator.readyWithin + .seconds(10))
                // Run 47273772474 ended "unreachable" after 4.5 s. Only that shape of failure gets one more
                // load, as Try again would, from the same cold state with an empty cache and no live link.
                let firstTook = loadStarted.duration(to: .now)
                if page.problem == FlatdError.unreachable.message(), firstTook >= .seconds(4) {
                    firstTry = "first try unreachable after \(Self.seconds(firstTook))"
                    loadStarted = ContinuousClock.now
                    coordinator.load()
                    _ = await eventually({ page.isReady || page.problem != nil },
                                         timeout: FlatWebView.Coordinator.readyWithin + .seconds(10))
                }
            }
        }
        // GitHub's runs failed here now and then (2026-12-03 and 12-04; never on this Mac, also not under load), and
        // their summary prints only a failure's first line: it says how far the load got.
        if !page.isReady {
            let elapsed = (firstTry.map { $0 + ", then " } ?? "") + Self.seconds(loadStarted.duration(to: .now))
            let kept = await cache.page(pairing: pairing.id, pin: home.pin) != nil
            let remote = remoteLog.lines
            let route = trace.lines
            let path = route.last { $0.contains(" path ") } ?? "no route choice"
            let latestRemote = route.last { $0.contains(" HTTP ") && $0.contains(":\(port)/") }
                ?? route.last { $0.contains(" remote policy ") }
                ?? "no remote probe result"
            Issue.record(Comment(rawValue: [
                "3D page not ready after \(elapsed) | remote: \(Self.short(remote, count: 2)) | \(path) | \(latestRemote)",
                page.problem.map { "problem: \($0)" } ?? "no problem",
                kept ? "page kept" : "nothing kept",
                "web view \(webView.isLoading ? "loading" : "idle") \(Int(webView.estimatedProgress * 100))%",
                "remote arrivals observed: \(Self.short(remote, count: remote.count))",
                "route trace: \(route.joined(separator: " | "))",
                Self.viewerLog(since: logFrom),
            ].joined(separator: "\n")))
        }
        #expect(await cache.page(pairing: pairing.id, pin: home.pin) != nil)
        #expect(store.liveBase == nil)
    }

    /// What a fake flatd wrote down so far: TLS accepts and failures, requests.
    private nonisolated static func arrivals(_ file: URL) -> [Arrival] {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap { try? JSONDecoder().decode(Arrival.self, from: Data($0.utf8)) }
    }

    private static func short(_ lines: [String], count: Int) -> String {
        lines.isEmpty ? "nothing" : lines.suffix(count).joined(separator: " | ")
    }

    private static func seconds(_ duration: Duration) -> String {
        let parts = duration.components
        return String(format: "%.1f s", Double(parts.seconds) + Double(parts.attoseconds) / 1e18)
    }

    /// The app's own 3D page log lines since `date` (this process; the reasons are logged as public).
    private static func viewerLog(since date: Date) -> String {
        guard let store = try? OSLogStore(scope: .currentProcessIdentifier),
              let entries = try? store.getEntries(
                at: store.position(date: date),
                matching: NSPredicate(format: "subsystem == %@ AND category == %@", "de.ares-empire.arestia", "viewer"))
        else { return "the log could not be read" }
        // The position alone let earlier tests' lines through (run 47273772474), so the date is checked per entry.
        let lines = entries.compactMap { $0 as? OSLogEntryLog }.filter { $0.date >= date }.map(\.composedMessage)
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
        let trace = RouteChoiceTrace()
        let homeLog = ArrivalLog(directory.appending(path: "home.arrivals"), trace: trace)
        let remoteLog = ArrivalLog(directory.appending(path: "remote.arrivals"), trace: trace)
        let watchHome = homeLog.watch(), watchRemote = remoteLog.watch()
        defer {
            watchHome.cancel()
            watchRemote.cancel()
        }
        // Enrollment from the home fake. A slow CI runner can drop one attempt at its caps (a known liveness limit:
        // the next snapshot retries); signal again, at most three times, as the next snapshot would.
        await RouteChoiceTrace.$current.withValue(trace) {
            for _ in 0..<3 {
                await RemoteEnrollment.signal(snapshot: initial, at: homeURL, connection: connection).value
                if (try? connection.current())?.remote != nil { break }
            }
        }
        let paired = try connection.current()
        guard let enrolled = paired.remote else {
            let home = homeLog.lines, remote = remoteLog.lines, route = trace.lines
            Issue.record(Comment(rawValue:
                "Remote listener missing after home enrollment | home: \(Self.short(home, count: 2))"
                + " | remote: \(Self.short(remote, count: 2)) | \(Self.short(route, count: 3))"
                + "\nHome arrivals observed: \(Self.short(home, count: home.count))"
                + "\nRemote arrivals observed: \(Self.short(remote, count: remote.count))"
                + "\nEnrollment trace: \(route.joined(separator: " | "))"))
            return
        }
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
