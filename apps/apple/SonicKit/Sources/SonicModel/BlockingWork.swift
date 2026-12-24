import Foundation
import os

/// Runs work that waits, such as reading a file through AVFoundation, on a queue
/// of its own instead of on one of Swift's threads.
///
/// Swift has one thread for each core, and the queues that AVFoundation answers on
/// draw on the same supply. Work that blocks in enough tasks at once takes them
/// all: then the answers it waits for are never given, and the app stands still
/// (GitHub's Macs, with three cores, did that in the tests of trim silence).
package enum BlockingWork {
    /// What `work` returns. It is told whether its task was cancelled, and should
    /// look now and then: nothing else stops it.
    package static func run<Result: Sendable>(
        on queue: DispatchQueue,
        _ work: @escaping @Sendable (_ isCancelled: () -> Bool) throws -> Result
    ) async throws -> Result {
        let cancelled = OSAllocatedUnfairLock(initialState: false)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                queue.async {
                    continuation.resume(with: Swift.Result { try work { cancelled.withLock { $0 } } })
                }
            }
        } onCancel: {
            cancelled.withLock { $0 = true }
        }
    }
}
