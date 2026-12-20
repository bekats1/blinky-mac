import Foundation
@testable import BlinkyCore

/// A clock that only moves when the test moves it, for code that acts once something has stayed the same for a
/// few milliseconds (`EarlyOpener`, `SpokenRequestPacer`, live typing). With the real clock such tests depend
/// on how busy the machine is: a 10 ms sleep can take 60 ms on a loaded CI runner, past a 40 ms window.
///
/// Pass `source` to the code under test, then call `advance(by:)` where the test used to sleep. Timers that
/// come due fire in order, each at its own instant, and what they start runs before the clock moves on.
final class ManualTime: @unchecked Sendable {
    private struct Sleeper {
        let id: Int
        let deadline: Duration
        let continuation: CheckedContinuation<Void, Error>
    }

    private let lock = NSLock()
    private let start = ContinuousClock.now
    private var elapsed: Duration = .zero
    private var nextID = 0
    private var sleepers: [Sleeper] = []
    /// Sleeps cancelled before they were registered.
    private var cancelled: Set<Int> = []

    deinit {
        for sleeper in sleepers { sleeper.continuation.resume(throwing: CancellationError()) }
    }

    /// The source to hand to the code under test.
    var source: TimeSource {
        TimeSource(now: { [self] in self.now }, sleep: { [self] in try await self.sleep(for: $0) })
    }

    var now: ContinuousClock.Instant { locked { start + elapsed } }

    /// How many waits are running, for a test that has to know a timer has started before it moves the clock.
    var pendingSleeps: Int { locked { sleepers.count } }

    /// Moves the clock forward. First lets the tasks that are about to start a wait start it, then fires the
    /// waits that come due, earliest first, setting the clock to each one's instant and letting what it starts
    /// run, including waits that come due before the end.
    @MainActor
    func advance(by duration: Duration) async {
        let target = locked { elapsed + duration }
        await runPendingTasks()
        while let due = takeNextDue(before: target) {
            due.resume()
            await runPendingTasks()
        }
        locked { elapsed = max(elapsed, target) }
        await runPendingTasks()
    }

    /// Lets everything already queued on the main actor run, and what that queues in turn. The code under test
    /// is all on the main actor, so this involves no real time.
    @MainActor
    func runPendingTasks() async {
        for _ in 0..<100 { await Task.yield() }
    }

    // MARK: Waiting

    private func sleep(for duration: Duration) async throws {
        guard duration > .zero else { return try Task.checkCancellation() }
        let id: Int = locked {
            nextID += 1
            return nextID
        }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let wasCancelled: Bool = locked {
                    if cancelled.remove(id) != nil { return true }
                    sleepers.append(Sleeper(id: id, deadline: elapsed + duration, continuation: continuation))
                    return false
                }
                if wasCancelled { continuation.resume(throwing: CancellationError()) }
            }
        } onCancel: {
            let continuation: CheckedContinuation<Void, Error>? = locked {
                if let index = sleepers.firstIndex(where: { $0.id == id }) { return sleepers.remove(at: index).continuation }
                cancelled.insert(id)
                return nil
            }
            continuation?.resume(throwing: CancellationError())
        }
    }

    /// Removes the earliest wait that is due by `target` and sets the clock to its instant.
    private func takeNextDue(before target: Duration) -> CheckedContinuation<Void, Error>? {
        locked {
            let due = sleepers.enumerated()
                .filter { $0.element.deadline <= target }
                .min { ($0.element.deadline, $0.element.id) < ($1.element.deadline, $1.element.id) }
            guard let due else { return nil }
            sleepers.remove(at: due.offset)
            elapsed = max(elapsed, due.element.deadline)
            return due.element.continuation
        }
    }

    private func locked<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }
}
