#if ARESTIA_UNIT_TESTS
import Foundation
import os

/// A bounded trace owned by a test and inherited by the work it starts.
nonisolated final class RouteChoiceTrace: Sendable {
    @TaskLocal static var current: RouteChoiceTrace?

    let start = ContinuousClock.now
    private let events = OSAllocatedUnfairLock(initialState: [String]())

    func record(_ event: @autoclosure () -> String) {
        let line = event()
        events.withLock {
            if $0.count == 200 { $0.removeFirst() }
            $0.append("+\(milliseconds())ms \(line)")
        }
    }

    var lines: [String] { events.withLock { $0 } }

    func milliseconds() -> Int64 {
        let elapsed = start.duration(to: .now).components
        return elapsed.seconds * 1_000 + elapsed.attoseconds / 1_000_000_000_000_000
    }

    static func endpoint(_ url: URL?) -> String {
        guard let url else { return "no URL" }
        let port = url.port.map { ":\($0)" } ?? ""
        return "\(url.scheme ?? "?")://\(url.host() ?? "?")\(port)\(url.path(percentEncoded: true))"
    }

    static func error(_ error: any Error) -> String {
        if error is Deadline.Expired { return "deadline expired" }
        if error is Deadline.Abandoned { return "admission closed" }
        if error is CancellationError { return "cancelled" }
        let failure = error as NSError
        return "\(failure.domain)(\(failure.code))"
    }
}
#endif
