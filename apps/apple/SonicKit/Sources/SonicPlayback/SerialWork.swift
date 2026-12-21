/// Runs jobs one after another, in the order they were given, off the main
/// actor. The player's library writes go through one of these, so a pause's
/// save can never land after the next episode's first save, however long
/// each takes; `flush` waits for everything given so far (before quitting,
/// and in tests).
final class SerialWork: Sendable {
    private enum Job: Sendable {
        case run(@Sendable () async -> Void)
        case barrier(CheckedContinuation<Void, Never>)
    }

    private let continuation: AsyncStream<Job>.Continuation

    init() {
        let (stream, continuation) = AsyncStream.makeStream(of: Job.self)
        self.continuation = continuation
        Task.detached(priority: .utility) {
            for await job in stream {
                switch job {
                case .run(let work): await work()
                case .barrier(let waiter): waiter.resume()
                }
            }
        }
    }

    deinit {
        continuation.finish()
    }

    /// Queues `work` after everything queued before it.
    func enqueue(_ work: @escaping @Sendable () async -> Void) {
        continuation.yield(.run(work))
    }

    /// Returns once every job queued before this call has run.
    func flush() async {
        await withCheckedContinuation { waiter in
            continuation.yield(.barrier(waiter))
        }
    }
}
