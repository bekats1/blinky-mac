import BlinkyCore
import Foundation

/// Writes `Trace` to ~/Library/Application Support/Blinky/trace.log: one line per event, with the time since
/// the request began. The file holds no words, and is cut back when it grows.
@MainActor
final class TraceFile {
    private let url: URL?
    private var began: ContinuousClock.Instant?
    private var last: ContinuousClock.Instant?
    private let clock = DateFormatter()
    private static let maxBytes = 300_000
    /// After this long with nothing to note, the next line starts a new request.
    private static let gap: Duration = .seconds(6)

    init() {
        clock.dateFormat = "HH:mm:ss"
        url = AppIdentity.supportURL("trace.log")
        guard let url, let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > Self.maxBytes,
              let data = try? Data(contentsOf: url) else { return }
        try? data.suffix(Self.maxBytes / 3).write(to: url, options: .atomic)
    }

    func write(_ text: String) {
        guard let url else { return }
        let now = ContinuousClock.now
        var lines = ""
        if began == nil || last.map({ now - $0 > Self.gap }) ?? true {
            began = now
            lines += "\n— \(clock.string(from: Date())) —\n"
        }
        last = now
        let seconds = began.map { (now - $0) / .seconds(1) } ?? 0
        lines += String(format: "%6.2f s  ", seconds) + text + "\n"
        guard let data = lines.data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }
}
