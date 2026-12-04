import Foundation
import os

/// Picker intervals are visible in Instruments under de.ares-empire.aresium / picker.
/// Synchronous spans distinguish main-thread work from actor work; async spans measure elapsed time only.
nonisolated enum PickerTiming {
    private static let log = OSLog(subsystem: "de.ares-empire.aresium", category: "picker")

    struct Interval {
        let name: StaticString
        let id: OSSignpostID
        #if DEBUG
        let start = ContinuousClock.now
        #endif

        func end(kind: String = "elapsed") {
            os_signpost(.end, log: PickerTiming.log, name: name, signpostID: id)
            #if DEBUG
            PickerTiming.record(name, elapsed: start.duration(to: .now), kind: kind)
            #endif
        }
    }

    static func begin(_ name: StaticString) -> Interval {
        let id = OSSignpostID(log: log)
        os_signpost(.begin, log: log, name: name, signpostID: id)
        return Interval(name: name, id: id)
    }

    static func measure<T>(_ name: StaticString, _ action: () throws -> T) rethrows -> T {
        let interval = begin(name)
        defer { interval.end(kind: Thread.isMainThread ? "main" : "worker") }
        return try action()
    }

    #if DEBUG
    private static func record(_ name: StaticString, elapsed: Duration, kind: String) {
        let (seconds, attoseconds) = elapsed.components
        let sample = Sample(name: String(describing: name), kind: kind,
                            ms: Double(seconds) * 1000 + Double(attoseconds) / 1e15)
        SettingsTiming.record(sample)
        recording?.append(sample)
        samples.withLock { values in
            if values != nil { values?.append(sample) }
        }
    }

    struct Sample: Sendable {
        let name: String
        let kind: String
        let ms: Double
    }
    /// Unit tests capture only their task and its actor calls; the UI timing experiment records globally as well,
    /// since SwiftUI render callbacks run outside the initiating task.
    final class Recording: Sendable {
        private let storage = OSAllocatedUnfairLock<[Sample]>(initialState: [])
        fileprivate func append(_ sample: Sample) { storage.withLock { $0.append(sample) } }
        var values: [Sample] { storage.withLock { $0 } }
    }
    @TaskLocal static var recording: Recording?
    private static let samples = OSAllocatedUnfairLock<[Sample]?>(initialState: nil)
    static func startRecording() { samples.withLock { $0 = [] } }
    static func finishRecording() -> [Sample] { samples.withLock { let result = $0 ?? []; $0 = nil; return result } }
    #endif
}
