import Foundation

/// Turns raw byte counts into percentage, smoothed speed and time remaining.
struct ProgressTracker {
    private(set) var stage = ""
    private(set) var done: Int64 = 0
    private(set) var total: Int64 = 0
    private(set) var speed: Double = 0            // bytes per second, smoothed
    private var startedAt: Date?
    private var lastSample: (time: Date, bytes: Int64)?

    mutating func update(stage: String, done: Int64, total: Int64) {
        let now = Date()
        // A new stage (e.g. write -> verify) restarts the measurements.
        if stage != self.stage || total != self.total || done < self.done {
            self = ProgressTracker()
            self.stage = stage
            self.total = total
        }
        if startedAt == nil, done > 0 { startedAt = now }

        if let last = lastSample {
            let dt = now.timeIntervalSince(last.time)
            if dt >= 1 {
                let instant = Double(done - last.bytes) / dt
                speed = speed == 0 ? instant : speed * 0.7 + instant * 0.3
                lastSample = (now, done)
            }
        } else {
            lastSample = (now, done)
        }
        self.done = done
    }

    var fraction: Double { total > 0 ? min(max(Double(done) / Double(total), 0), 1) : 0 }
    var percent: Int { Int((fraction * 100).rounded(.down)) }

    var elapsed: TimeInterval { startedAt.map { Date().timeIntervalSince($0) } ?? 0 }

    /// nil until there's enough data for a sensible estimate.
    var remaining: TimeInterval? {
        guard speed > 0, elapsed > 3, total > done else { return total > 0 && done >= total ? 0 : nil }
        return Double(total - done) / speed
    }

    var bytesText: String { "\(formatBytes(done)) of \(formatBytes(total))" }
    var speedText: String { speed > 0 ? "\(formatBytes(Int64(speed)))/s" : "" }
    var remainingText: String {
        guard let r = remaining else { return "Estimating time…" }
        return r < 1 ? "Almost done" : "About \(formatDuration(r)) remaining"
    }
}
