import Foundation

/// Where a timer gets the time: the current instant and a way to wait. The app always uses `.real`. Tests of
/// code that acts after the words or the screen have stayed the same for some milliseconds pass a clock they
/// move forward themselves, so whether a timer has fired never depends on how busy the machine is.
public struct TimeSource: Sendable {
    /// The current instant.
    public let now: @Sendable () -> ContinuousClock.Instant
    /// Waits this long. Throws `CancellationError` when the waiting task is cancelled, as `Task.sleep` does.
    public let sleep: @Sendable (Duration) async throws -> Void

    public init(now: @escaping @Sendable () -> ContinuousClock.Instant,
                sleep: @escaping @Sendable (Duration) async throws -> Void) {
        self.now = now
        self.sleep = sleep
    }

    /// The real clock.
    public static let real = TimeSource(now: { ContinuousClock.now }, sleep: { try await Task.sleep(for: $0) })
}
