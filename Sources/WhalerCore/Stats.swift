import Foundation

/// One reading from `/containers/{id}/stats`, reduced to what the UI shows.
public struct StatsSample: Sendable, Equatable {
    public var time: Date
    /// Percent of one core, like `docker stats` (400% = four busy cores).
    public var cpuPercent: Double
    public var memoryUsed: Int64
    public var memoryLimit: Int64
    public var networkRx: Int64
    public var networkTx: Int64
    public var blockRead: Int64
    public var blockWrite: Int64
    public var pids: Int

    public init(time: Date, cpuPercent: Double, memoryUsed: Int64, memoryLimit: Int64,
                networkRx: Int64, networkTx: Int64, blockRead: Int64, blockWrite: Int64, pids: Int) {
        self.time = time
        self.cpuPercent = cpuPercent
        self.memoryUsed = memoryUsed
        self.memoryLimit = memoryLimit
        self.networkRx = networkRx
        self.networkTx = networkTx
        self.blockRead = blockRead
        self.blockWrite = blockWrite
        self.pids = pids
    }

    public var memoryFraction: Double {
        memoryLimit > 0 ? Double(memoryUsed) / Double(memoryLimit) : 0
    }
}

struct RawStats: Decodable {
    struct CPU: Decodable {
        struct Usage: Decodable {
            let total_usage: UInt64?
            let percpu_usage: [UInt64]?
        }
        let cpu_usage: Usage?
        let system_cpu_usage: UInt64?
        let online_cpus: Int?
    }

    struct Memory: Decodable {
        let usage: UInt64?
        let limit: UInt64?
        let stats: [String: UInt64]?

        enum CodingKeys: String, CodingKey { case usage, limit, stats }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            usage = c.lenient(.usage, nil)
            limit = c.lenient(.limit, nil)
            stats = c.lenient(.stats, nil)
        }
    }

    struct Network: Decodable {
        let rx_bytes: UInt64?
        let tx_bytes: UInt64?
    }

    struct BlockIO: Decodable {
        struct Entry: Decodable {
            let op: String?
            let value: UInt64?
        }
        let io_service_bytes_recursive: [Entry]?
    }

    struct Pids: Decodable {
        let current: Int?
    }

    let cpu_stats: CPU?
    let precpu_stats: CPU?
    let memory_stats: Memory?
    let networks: [String: Network]?
    let blkio_stats: BlockIO?
    let pids_stats: Pids?
}

extension StatsSample {
    init(raw: RawStats, time: Date = .now) {
        let cpu = raw.cpu_stats
        let previous = raw.precpu_stats
        let cpuDelta = Double(cpu?.cpu_usage?.total_usage ?? 0) - Double(previous?.cpu_usage?.total_usage ?? 0)
        let systemDelta = Double(cpu?.system_cpu_usage ?? 0) - Double(previous?.system_cpu_usage ?? 0)
        let cores = Double(cpu?.online_cpus ?? cpu?.cpu_usage?.percpu_usage?.count ?? 1)
        let cpuPercent = (previous?.system_cpu_usage ?? 0) > 0 && systemDelta > 0 && cpuDelta > 0
            ? cpuDelta / systemDelta * cores * 100
            : 0

        // Like the docker CLI: page cache that can be dropped isn't "used".
        let memory = raw.memory_stats
        let stats = memory?.stats ?? [:]
        let cache = stats["inactive_file"] ?? stats["total_inactive_file"] ?? stats["cache"] ?? 0
        let usage = memory?.usage ?? 0
        let used = usage > cache ? usage - cache : usage

        let networks = raw.networks?.values ?? [:].values
        let blockIO = raw.blkio_stats?.io_service_bytes_recursive ?? []
        func block(_ op: String) -> Int64 {
            Int64(clamping: blockIO.filter { $0.op?.lowercased() == op }.reduce(UInt64(0)) { $0 &+ ($1.value ?? 0) })
        }

        self.init(
            time: time,
            cpuPercent: cpuPercent,
            memoryUsed: Int64(clamping: used),
            memoryLimit: Int64(clamping: memory?.limit ?? 0),
            networkRx: Int64(clamping: networks.reduce(UInt64(0)) { $0 &+ ($1.rx_bytes ?? 0) }),
            networkTx: Int64(clamping: networks.reduce(UInt64(0)) { $0 &+ ($1.tx_bytes ?? 0) }),
            blockRead: block("read"),
            blockWrite: block("write"),
            pids: raw.pids_stats?.current ?? 0
        )
    }
}
