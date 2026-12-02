import Foundation
import Observation
import WhalerCore

/// Live stats for one container. One object per container, so a tick only
/// redraws the views that show that container.
@MainActor @Observable
final class ContainerMetrics {
    struct Point: Identifiable {
        let time: Date
        let cpu: Double
        let memory: Double
        let rx: Double
        let tx: Double
        let read: Double
        let write: Double

        var id: Date { time }
    }

    static let capacity = 90

    private(set) var points: [Point] = []
    /// Smoothed for display; charts use the raw points.
    private(set) var cpu: Double = 0
    private(set) var memory: Int64 = 0
    private(set) var memoryLimit: Int64 = 0
    private(set) var rxRate: Double = 0
    private(set) var txRate: Double = 0
    private(set) var readRate: Double = 0
    private(set) var writeRate: Double = 0
    private(set) var pids = 0
    private(set) var isLive = false

    @ObservationIgnored private var previous: StatsSample?

    func record(_ sample: StatsSample) {
        var rx = 0.0, tx = 0.0, read = 0.0, write = 0.0
        if let previous {
            let seconds = max(0.25, sample.time.timeIntervalSince(previous.time))
            func rate(_ a: Int64, _ b: Int64) -> Double { max(0, Double(a - b) / seconds) }
            rx = rate(sample.networkRx, previous.networkRx)
            tx = rate(sample.networkTx, previous.networkTx)
            read = rate(sample.blockRead, previous.blockRead)
            write = rate(sample.blockWrite, previous.blockWrite)
        }
        let first = previous == nil
        // Resuming after a pause: the old history has a hole in it, and a
        // line drawn across the hole would invent data. Start fresh.
        if first, let last = points.last, sample.time.timeIntervalSince(last.time) > 5 {
            points = []
        }
        previous = sample

        cpu = first || !isLive ? sample.cpuPercent : cpu * 0.6 + sample.cpuPercent * 0.4
        memory = sample.memoryUsed
        memoryLimit = sample.memoryLimit
        rxRate = rx
        txRate = tx
        readRate = read
        writeRate = write
        pids = sample.pids
        isLive = true

        points.append(Point(time: sample.time, cpu: sample.cpuPercent, memory: Double(sample.memoryUsed),
                            rx: rx, tx: tx, read: read, write: write))
        let horizon = sample.time.addingTimeInterval(-Double(Self.capacity))
        if let stale = points.firstIndex(where: { $0.time >= horizon }), stale > 0 { points.removeFirst(stale) }
        if points.count > Self.capacity { points.removeFirst(points.count - Self.capacity) }
    }

    /// The stream ended (container stopped or nobody is looking).
    func pause() {
        isLive = false
        previous = nil
    }

    func reset() {
        pause()
        points = []
        cpu = 0
        memory = 0
    }

    /// Memory against a limit someone actually set. Docker reports the VM's
    /// total memory as the "limit" when there is none, which isn't one.
    func memoryFraction(hostMemory: Int64?) -> Double? {
        guard memoryLimit > 0 else { return nil }
        if let hostMemory, memoryLimit >= hostMemory - 64 * 1024 * 1024 { return nil }
        return min(1, Double(memory) / Double(memoryLimit))
    }
}
