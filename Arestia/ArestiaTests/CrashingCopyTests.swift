import Foundation
import os
import Testing
import WebKit
@testable import Arestia

// Codex's review of the 3D page, finding 3: a kept copy that crashes WebKit again and again no longer stands in the
// way of its own repair.

private func cacheFolder() -> URL {
    FileManager.default.temporaryDirectory.appending(path: "arestia-viewer-tests-" + UUID().uuidString)
}

@MainActor
struct CrashingCopyTests {
    @Test func earlyEndsCountPerPageAndALongLifeForgetsThem() {
        var ends = EarlyEnds()
        #expect(ends.trusts("a"))
        ends.ended("a")
        #expect(ends.trusts("a"))                                       // once may be WebKit's own doing
        ends.ended("a")
        #expect(!ends.trusts("a") && ends.trusts("b"))
        ends.ended(nil)                                                 // no document shown: not counted
        ends.lived("b")
        #expect(!ends.trusts("a"))
        ends.lived("a")                                                 // it lived longer once: afresh
        #expect(ends.trusts("a"))
        ends.ended("a")
        ends.ended("b")
        ends.ended("a")
        #expect(ends.trusts("a"))                                       // not in a row
    }

    /// The kept copy ends WebKit early, again and again, while flatd's page is slow to come: after two early ends the
    /// reloads stop showing the copy, they end in Try again, and Try again shows nothing of the copy, fetches flatd's
    /// page whole (no If-None-Match) and shows it once its slow answer arrives.
    @Test(.timeLimit(.minutes(1))) func tryAgainAfterACrashingCopyFetchesFlatdsPageWhole() async throws {
        // Each step may take as long as it needs; the test ends a few seconds before the one-minute limit so that a
        // hang reports its step instead of a bare time limit.
        let finishBy = ContinuousClock.now + .seconds(55)
        let cache = ViewerPageCache(folder: cacheFolder())
        let broken = Data("<!doctype html><p>made-up page that ends WebKit</p>".utf8)
        let (store, transport, _, _) = Flat.store()
        transport.answer("GET /viewer") {
            // Hold each response until its own request is cancelled by the next simulated crash.
            let withheld = AsyncStream<Void>.makeStream()
            defer { withheld.continuation.finish() }
            for await _ in withheld.stream {}
        }
        let requests = OSAllocatedUnfairLock(initialState: [URLRequest]())
        transport.afterResume = { request in
            if request.url?.path() == "/viewer" { requests.withLock { $0.append(request) } }
        }
        var commits = 0
        let page = FlatPage()
        let coordinator = FlatWebView.Coordinator(store: store, page: page, cache: cache)
        defer {
            coordinator.retire()
            cache.removeAll()
        }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = coordinator
        coordinator.webView = webView
        coordinator.onDocumentCommit = { commits += 1 }

        func wait(_ step: String, for condition: () -> Bool) async throws {
            let timeout = max(.zero, ContinuousClock.now.duration(to: finishBy))
            let completed = await eventually({ condition() || page.problem != nil }, timeout: timeout) && condition()
            if !completed {
                let shown = coordinator.shown.map { "\($0.source) \($0.sha256 ?? "?")" } ?? "none"
                let sent = requestSummary(transport.sent)
                Issue.record(Comment(rawValue: "\(step) did not complete. Shown: \(shown), problem: \(page.problem ?? "none"), "
                                     + "commits: \(commits), requests: \(sent.isEmpty ? "none" : sent)"))
            }
            try #require(completed)
        }

        func request(_ number: Int, _ step: String) async throws -> URLRequest {
            try await wait(step) { requests.withLock { $0.count >= number } }
            return requests.withLock { $0[number - 1] }
        }

        var saved = false
        var savedHash: String?
        let save = Task {
            savedHash = await cache.save(broken, etag: "\"v1\"", pairing: Flat.id, pin: Flat.pin)
            saved = true
        }
        defer { save.cancel() }
        try await wait("Saving the kept copy") { saved }
        let brokenHash = try #require(savedHash)

        coordinator.load("0-0")
        try await wait("First copy commit") { commits >= 1 }
        #expect(coordinator.shown?.source == "copy" && coordinator.shown?.sha256 == brokenHash)
        let first = try await request(1, "First conditional viewer request")
        #expect(first.value(forHTTPHeaderField: "If-None-Match") == "\"v1\"")
        coordinator.webViewWebContentProcessDidTerminate(webView)        // 1: the copy again, it may have been WebKit
        try await wait("Copy commit after the first crash") { commits >= 2 }
        #expect(coordinator.shown?.source == "copy" && coordinator.shown?.sha256 == brokenHash)
        let second = try await request(2, "Conditional viewer request after the first crash")
        #expect(second.value(forHTTPHeaderField: "If-None-Match") == "\"v1\"")
        coordinator.webViewWebContentProcessDidTerminate(webView)        // 2: no copy any more, flatd's page whole
        let third = try await request(3, "Whole viewer request after the second crash")
        #expect(third.value(forHTTPHeaderField: "If-None-Match") == nil)
        #expect(coordinator.shown == nil)
        for _ in 0..<(FlatWebView.Coordinator.maxAutomaticReloads - 1) {
            coordinator.webViewWebContentProcessDidTerminate(webView)
        }
        #expect(page.problem == String(localized: "The 3D flat didn't start."))

        // flatd has a fixed page now, slow to come. Try again: nothing of the copy, flatd's page asked for whole.
        let repairedPage = AsyncStream<Void>.makeStream()
        defer { repairedPage.continuation.finish() }
        transport.answer("GET /viewer", body: ["page": "made up, healthy"]) {
            for await _ in repairedPage.stream {}
        }
        page.reload()
        coordinator.load("1-0")
        let retry = try await request(4, "Whole viewer request after Try again")
        #expect(retry.value(forHTTPHeaderField: "If-None-Match") == nil)
        #expect(coordinator.shown == nil && page.problem == nil)       // still waiting, the copy never shown
        repairedPage.continuation.finish()
        try await wait("Repaired page commit") { commits >= 3 }
        #expect(coordinator.shown?.source == "flatd")
        let healthy = try #require(coordinator.shown?.sha256)
        #expect(healthy != brokenHash)
        var read = false
        var cachedHash: String?
        let readBack = Task {
            cachedHash = await cache.page(pairing: Flat.id, pin: Flat.pin)?.sha256
            read = true
        }
        defer { readBack.cancel() }
        try await wait("Reading back the repaired copy") { read }
        #expect(cachedHash == healthy)
        _ = webView
    }
}
