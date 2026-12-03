import os

/// Invalidates work across suspension points and in callbacks made off the main actor.
nonisolated final class StoreWorkGeneration: Sendable {
    private let value = OSAllocatedUnfairLock(initialState: 0)

    var current: Int { value.withLock { $0 } }

    func advance() { value.withLock { $0 &+= 1 } }
}
