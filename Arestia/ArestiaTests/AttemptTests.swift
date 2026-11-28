import Testing
import os
@testable import Arestia

struct AttemptTests {
    @Test func anAbandonedWorkerKeepsItsSlotAndAnExpiredQueuedJobIsDropped() async throws {
        let executor = BlockingExecutor(limit: 1)
        let stall = BlockingStep()
        defer { stall.release() }
        let cap = Deadline(after: .seconds(10))
        let running = Attempt<Void>(until: cap)
        executor.submit(for: running) { stall.wait() }
        try #require(await eventually { stall.entered })
        running.interrupt(with: CancellationError())

        let dropped = OSAllocatedUnfairLock(initialState: false)
        let queued = Attempt<Void>(until: cap)
        executor.submit(for: queued, finished: { dropped.withLock { $0 = true } }) {
            Issue.record("An ended job reached the worker")
        }
        #expect(!dropped.withLock { $0 })
        queued.interrupt(with: Deadline.Expired())
        #expect(dropped.withLock { $0 })

        let next = OSAllocatedUnfairLock(initialState: false)
        executor.submit {
            #expect(stall.exited)
            next.withLock { $0 = true }
        }
        #expect(!next.withLock { $0 })
        stall.release()
        #expect(await eventually { next.withLock { $0 } })
    }

    @Test func firstEndingWinsAndCommitAfterEndIsRefused() async throws {
        let cap = Deadline(after: .seconds(5))
        let attempt = Attempt<Int>(until: cap)
        try attempt.commit {}
        #expect(attempt.end(.failure(CancellationError())))
        let outcome = await cap.wait(for: attempt)
        #expect(outcome.committed)
        #expect(throws: CancellationError.self) { try outcome.result.get() }
        #expect(!attempt.end(.success(1)))
        #expect(throws: Deadline.Abandoned.self) {
            try attempt.commit { Issue.record("A finished attempt committed") }
        }
    }

    @Test func failureCleanupsRunOnceAndSuccessDiscardsThem() async {
        let cap = Deadline(after: .seconds(5))
        let failed = Attempt<Int>(until: cap)
        let succeeded = Attempt<Int>(until: cap)
        let count = OSAllocatedUnfairLock(initialState: 0)
        let cleanup: @Sendable () -> Void = { count.withLock { $0 += 1 } }
        failed.onFailure(cleanup)
        failed.end(.failure(CancellationError()))
        failed.end(.failure(CancellationError()))
        failed.onFailure(cleanup)
        succeeded.onFailure(cleanup)
        succeeded.end(.success(1))
        succeeded.onFailure(cleanup)
        #expect(count.withLock { $0 } == 2)
    }
}
