import AppKit
import BlinkyCore

/// The timers Blinky started. They survive a restart, and ring late rather than never.
@MainActor
final class TimerCenter {
    /// Time is up.
    var onRing: (BlinkyTimer) -> Void = { _ in }
    private(set) var running: [BlinkyTimer] = [] { didSet { save() } }
    private var clock: Timer?
    private var bell: Task<Void, Never>?
    private let defaults: UserDefaults
    private static let key = "dotTimers"

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    /// Picks up the timers from before the app was last closed.
    func resume() {
        guard let data = defaults.data(forKey: Self.key), let saved = try? JSONDecoder().decode([BlinkyTimer].self, from: data) else { return }
        running = saved
        ringWhatIsDue()
    }

    func start(seconds: Int, name: String?) {
        let now = Date()
        running.append(BlinkyTimer(name: name.flatMap { $0.isEmpty ? nil : $0 }, start: now, end: now.addingTimeInterval(Double(seconds))))
        running.sort { $0.end < $1.end }
        schedule()
    }

    func cancel(_ id: UUID) {
        running.removeAll { $0.id == id }
        schedule()
    }

    /// Nil: all of them. False when there was nothing to cancel.
    func cancel(named name: String?) -> Bool {
        let before = running.count
        running.removeAll { timer in name.map { timer.name?.localizedCaseInsensitiveContains($0) ?? false } ?? true }
        schedule()
        return running.count < before
    }

    func silence() { bell?.cancel() }

    private func schedule() {
        clock?.invalidate()
        guard let next = running.first else { return }
        // A date, not a wait: it rings right after the Mac wakes if it slept through it.
        let timer = Timer(fire: next.end, interval: 0, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.ringWhatIsDue() } }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        clock = timer
    }

    private func ringWhatIsDue() {
        let now = Date()
        let due = running.filter { $0.end <= now.addingTimeInterval(0.2) }
        running.removeAll { due.contains($0) }
        schedule()
        guard !due.isEmpty else { return }
        due.forEach(onRing)
        bell?.cancel()
        bell = Task {
            for _ in 0..<4 {
                NSSound(named: "Glass")?.play()
                do { try await Task.sleep(for: .seconds(1.1)) } catch { return }
            }
        }
    }

    private func save() { defaults.set(try? JSONEncoder().encode(running), forKey: Self.key) }
}
