import Foundation

// Docker's JSON is loose (nulls, missing keys across API versions), so models
// decode leniently and fall back to sensible defaults.

extension KeyedDecodingContainer {
    func lenient<T: Decodable>(_ key: Key, _ fallback: @autoclosure () -> T) -> T {
        ((try? decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback()
    }
}

// MARK: - Containers

public enum ContainerState: String, Sendable, Hashable {
    case created, running, paused, restarting, removing, exited, dead, unknown

    public var isActive: Bool { self == .running || self == .paused || self == .restarting }
}

public enum ContainerHealth: Sendable, Hashable {
    case none, starting, healthy, unhealthy
}

public struct PortMapping: Decodable, Hashable, Sendable {
    public let ip: String?
    public let privatePort: Int
    public let publicPort: Int?
    public let type: String

    enum CodingKeys: String, CodingKey {
        case ip = "IP", privatePort = "PrivatePort", publicPort = "PublicPort", type = "Type"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ip = c.lenient(.ip, nil)
        privatePort = c.lenient(.privatePort, 0)
        publicPort = c.lenient(.publicPort, nil)
        type = c.lenient(.type, "tcp")
    }
}

public struct MountPoint: Decodable, Hashable, Sendable {
    public let type: String
    public let name: String?
    public let source: String
    public let destination: String
    public let readWrite: Bool

    enum CodingKeys: String, CodingKey {
        case type = "Type", name = "Name", source = "Source", destination = "Destination", readWrite = "RW"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        type = c.lenient(.type, "")
        name = c.lenient(.name, nil)
        source = c.lenient(.source, "")
        destination = c.lenient(.destination, "")
        readWrite = c.lenient(.readWrite, true)
    }
}

public struct ContainerSummary: Decodable, Identifiable, Hashable, Sendable {
    public let id: String
    public let names: [String]
    public let image: String
    public let imageID: String
    public let command: String
    public let created: Date
    public let state: ContainerState
    public let status: String
    public let ports: [PortMapping]
    public let labels: [String: String]
    public let mounts: [MountPoint]

    enum CodingKeys: String, CodingKey {
        case id = "Id", names = "Names", image = "Image", imageID = "ImageID", command = "Command"
        case created = "Created", state = "State", status = "Status", ports = "Ports"
        case labels = "Labels", mounts = "Mounts"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        names = c.lenient(.names, [])
        image = c.lenient(.image, "")
        imageID = c.lenient(.imageID, "")
        command = c.lenient(.command, "")
        created = Date(timeIntervalSince1970: TimeInterval(c.lenient(.created, 0)))
        state = ContainerState(rawValue: c.lenient(.state, "")) ?? .unknown
        status = c.lenient(.status, "")
        ports = c.lenient(.ports, [])
        labels = c.lenient(.labels, [:])
        mounts = c.lenient(.mounts, [])
    }

    public var name: String {
        let raw = names.first ?? String(id.prefix(12))
        return raw.hasPrefix("/") ? String(raw.dropFirst()) : raw
    }

    public var project: String? { labels["com.docker.compose.project"] }
    public var service: String? { labels["com.docker.compose.service"] }

    /// Service name inside a compose project, otherwise the container name.
    public var displayName: String {
        if let service, labels["com.docker.compose.oneoff"]?.lowercased() != "true" { return service }
        return name
    }

    public var shortID: String { String(id.prefix(12)) }

    /// The image without registry, namespace or digest:
    /// `public.ecr.aws/docker/library/postgres:18` → `postgres:18`,
    /// `sha256:abc…` → a short id.
    public var shortImage: String {
        if image.hasPrefix("sha256:") { return String(image.dropFirst(7).prefix(12)) }
        let withoutDigest = image.split(separator: "@").first.map(String.init) ?? image
        return withoutDigest.split(separator: "/").last.map(String.init) ?? withoutDigest
    }

    public var health: ContainerHealth {
        if status.contains("(unhealthy)") { return .unhealthy }
        if status.contains("(healthy)") { return .healthy }
        if status.contains("health: starting") { return .starting }
        return .none
    }

    /// Exit code parsed from "Exited (137) 3 weeks ago".
    public var exitCode: Int? {
        guard state == .exited || state == .dead,
              let open = status.firstIndex(of: "("),
              let close = status[open...].firstIndex(of: ")") else { return nil }
        return Int(status[status.index(after: open)..<close])
    }

    /// A stop that didn't come from SIGTERM/SIGKILL or a clean exit.
    public var exitedWithError: Bool {
        guard let code = exitCode else { return state == .dead }
        return ![0, 130, 137, 143].contains(code)
    }

    /// Docker's relative age, compacted: "Up 2 hours (healthy)" → "2h",
    /// "Exited (0) 3 weeks ago" → "3w ago", "Up Less than a second" → "now".
    public var age: String? {
        var text = status
        if let paren = text.firstIndex(of: "(") , state != .exited, state != .dead, state != .restarting {
            text = String(text[..<paren])
        }
        let words = text.replacingOccurrences(of: #"\(.*?\)"#, with: "", options: .regularExpression)
            .split(separator: " ").map { $0.lowercased() }
        guard let first = words.first, ["up", "exited", "restarting", "dead"].contains(first) else { return nil }
        let rest = Array(words.dropFirst())
        let ago = rest.last == "ago"
        let span = ago ? Array(rest.dropLast()) : rest
        guard let short = Self.compact(span) else { return nil }
        return ago && short != "now" ? "\(short) ago" : short
    }

    private static func compact(_ words: [String]) -> String? {
        let joined = words.joined(separator: " ")
        if joined.isEmpty { return nil }
        if joined.hasPrefix("less than") { return "now" }
        let units: [(String, String)] = [("second", "s"), ("minute", "m"), ("hour", "h"), ("day", "d"), ("week", "w"), ("month", "mo"), ("year", "y")]
        guard let unit = units.first(where: { joined.contains($0.0) })?.1 else { return nil }
        let count = words.first.flatMap(Int.init) ?? 1   // "about an hour", "a minute"
        return "\(count)\(unit)"
    }

    /// Ordering for "worst first": 0 healthy … 4 failing.
    public var severity: Int {
        switch state {
        case .dead: 4
        case .exited: exitedWithError ? 4 : 0
        case .restarting: 3
        case .running:
            switch health {
            case .unhealthy: 3
            case .starting: 2
            default: 1
            }
        case .paused, .removing: 2
        case .created, .unknown: 0
        }
    }

    /// Host-published ports, deduplicated across IPv4/IPv6 bindings.
    public var publishedPorts: [PortMapping] {
        var seen = Set<String>()
        return ports
            .filter { $0.publicPort != nil }
            .sorted { ($0.publicPort ?? 0, $0.privatePort) < ($1.publicPort ?? 0, $1.privatePort) }
            .filter { seen.insert("\($0.publicPort ?? 0)/\($0.type)").inserted }
    }
}

/// Containers grouped the way compose thinks of them.
public struct ContainerGroup: Identifiable, Hashable, Sendable {
    public static let standaloneID = "\u{0}standalone"

    public let id: String
    public let project: String?
    public let containers: [ContainerSummary]

    public init(id: String, project: String?, containers: [ContainerSummary]) {
        self.id = id
        self.project = project
        self.containers = containers
    }

    public var title: String { project ?? "Standalone" }
    public var runningCount: Int { containers.count { $0.state == .running } }
    public var workingDirectory: String? { containers.first?.labels["com.docker.compose.project.working_dir"] }

    public static func make(from containers: [ContainerSummary]) -> [ContainerGroup] {
        let byProject = Dictionary(grouping: containers) { $0.project }
        var groups = byProject.compactMap { project, members -> ContainerGroup? in
            guard let project else { return nil }
            return ContainerGroup(id: project, project: project, containers: members.sorted(by: Self.order))
        }
        groups.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        if let loose = byProject[nil], !loose.isEmpty {
            groups.append(ContainerGroup(id: standaloneID, project: nil, containers: loose.sorted(by: Self.order)))
        }
        return groups
    }

    private static func order(_ a: ContainerSummary, _ b: ContainerSummary) -> Bool {
        a.displayName.localizedStandardCompare(b.displayName) == .orderedAscending
    }
}

// MARK: - Inspect

public struct ContainerDetail: Decodable, Sendable {
    public struct StateInfo: Decodable, Sendable {
        public struct HealthInfo: Decodable, Sendable {
            public let Status: String?
            public let FailingStreak: Int?
        }
        public let Status: String?
        public let Running: Bool?
        public let Paused: Bool?
        public let Restarting: Bool?
        public let OOMKilled: Bool?
        public let Pid: Int?
        public let ExitCode: Int?
        public let Error: String?
        public let StartedAt: String?
        public let FinishedAt: String?
        public let Health: HealthInfo?
    }

    public struct ConfigInfo: Decodable, Sendable {
        public let Hostname: String?
        public let User: String?
        public let Env: [String]?
        public let Cmd: [String]?
        public let Entrypoint: [String]?
        public let Image: String?
        public let WorkingDir: String?
        public let Labels: [String: String]?
        public let Tty: Bool?
    }

    public struct HostConfigInfo: Decodable, Sendable {
        public struct RestartPolicyInfo: Decodable, Sendable {
            public let Name: String?
            public let MaximumRetryCount: Int?
        }
        public let RestartPolicy: RestartPolicyInfo?
        public let NetworkMode: String?
        public let Memory: Int64?
        public let NanoCpus: Int64?
    }

    public struct NetworkInfo: Decodable, Sendable {
        public struct Endpoint: Decodable, Sendable {
            public let IPAddress: String?
            public let Gateway: String?
            public let MacAddress: String?
            public let Aliases: [String]?
        }
        public let Networks: [String: Endpoint]?
    }

    public let Id: String
    public let Name: String?
    public let Created: String?
    public let RestartCount: Int?
    public let State: StateInfo?
    public let Config: ConfigInfo?
    public let HostConfig: HostConfigInfo?
    public let Mounts: [MountPoint]?
    public let NetworkSettings: NetworkInfo?

    public var isTTY: Bool { Config?.Tty ?? false }
}

// MARK: - Engine

public struct EngineInfo: Decodable, Sendable, Equatable {
    public let Name: String?
    public let ServerVersion: String?
    public let OperatingSystem: String?
    public let OSType: String?
    public let Architecture: String?
    public let KernelVersion: String?
    public let NCPU: Int?
    public let MemTotal: Int64?
    public let Containers: Int?
    public let ContainersRunning: Int?
    public let Images: Int?
}

// MARK: - Images

public struct ImageSummary: Decodable, Identifiable, Hashable, Sendable {
    public let id: String
    public let repoTags: [String]
    public let created: Date
    public let size: Int64
    public let sharedSize: Int64
    public let containers: Int
    public let labels: [String: String]

    enum CodingKeys: String, CodingKey {
        case id = "Id", repoTags = "RepoTags", created = "Created", size = "Size"
        case sharedSize = "SharedSize", containers = "Containers", labels = "Labels"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        repoTags = c.lenient(.repoTags, []).filter { $0 != "<none>:<none>" }
        created = Date(timeIntervalSince1970: TimeInterval(c.lenient(.created, 0)))
        size = c.lenient(.size, 0)
        sharedSize = max(0, c.lenient(.sharedSize, 0))
        containers = c.lenient(.containers, -1)
        labels = c.lenient(.labels, [:])
    }

    public var shortID: String { String(id.replacingOccurrences(of: "sha256:", with: "").prefix(12)) }
    public var isDangling: Bool { repoTags.isEmpty }

    /// ("postgres", "18") from the first tag, splitting on the last colon
    /// that isn't part of a registry host:port.
    public var repository: String { Self.split(repoTags.first).repository }
    public var tag: String { Self.split(repoTags.first).tag }

    static func split(_ reference: String?) -> (repository: String, tag: String) {
        guard let reference else { return ("<none>", "<none>") }
        if let colon = reference.lastIndex(of: ":"), !reference[colon...].contains("/") {
            return (String(reference[..<colon]), String(reference[reference.index(after: colon)...]))
        }
        return (reference, "latest")
    }
}

// MARK: - Volumes

public struct Volume: Decodable, Identifiable, Hashable, Sendable {
    public struct Usage: Decodable, Hashable, Sendable {
        public let Size: Int64
        public let RefCount: Int
    }

    public let name: String
    public let driver: String
    public let mountpoint: String
    public let createdAt: Date?
    public let labels: [String: String]
    public let usage: Usage?

    public var id: String { name }

    enum CodingKeys: String, CodingKey {
        case name = "Name", driver = "Driver", mountpoint = "Mountpoint", createdAt = "CreatedAt"
        case labels = "Labels", usage = "UsageData"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        driver = c.lenient(.driver, "local")
        mountpoint = c.lenient(.mountpoint, "")
        createdAt = (c.lenient(.createdAt, nil) as String?).flatMap(DockerDate.parse)
        labels = c.lenient(.labels, [:])
        usage = c.lenient(.usage, nil)
    }

    /// Anonymous volumes are named with a 64-character hex id.
    public var isAnonymous: Bool {
        name.count == 64 && name.allSatisfy(\.isHexDigit)
    }

    public var project: String? { labels["com.docker.compose.project"] }
}

struct VolumeList: Decodable {
    let Volumes: [Volume]?
}

// MARK: - Disk usage & pruning

public struct DiskUsage: Decodable, Sendable {
    public struct ContainerUsage: Decodable, Sendable {
        public let Id: String
        public let State: String?
        public let SizeRw: Int64?
    }

    public struct BuildCacheRecord: Decodable, Sendable {
        public let ID: String?
        public let Size: Int64?
        public let InUse: Bool?
        public let Shared: Bool?
    }

    public let LayersSize: Int64?
    public let Images: [ImageSummary]?
    public let Containers: [ContainerUsage]?
    public let Volumes: [Volume]?
    public let BuildCache: [BuildCacheRecord]?

    public struct Category: Sendable, Equatable {
        public var total: Int64
        public var reclaimable: Int64
        public var count: Int
    }

    public var images: Category {
        let all = Images ?? []
        let unused = all.filter { $0.containers == 0 }.reduce(Int64(0)) { $0 + max(0, $1.size - $1.sharedSize) }
        return Category(total: LayersSize ?? all.reduce(0) { $0 + $1.size }, reclaimable: unused, count: all.count)
    }

    public var containers: Category {
        let all = Containers ?? []
        let stopped = all.filter { $0.State != "running" }
        return Category(
            total: all.reduce(0) { $0 + max(0, $1.SizeRw ?? 0) },
            reclaimable: stopped.reduce(0) { $0 + max(0, $1.SizeRw ?? 0) },
            count: all.count
        )
    }

    public var volumes: Category {
        let all = Volumes ?? []
        return Category(
            total: all.reduce(0) { $0 + max(0, $1.usage?.Size ?? 0) },
            reclaimable: all.filter { ($0.usage?.RefCount ?? 1) == 0 && $0.isAnonymous }.reduce(0) { $0 + max(0, $1.usage?.Size ?? 0) },
            count: all.count
        )
    }

    public var buildCache: Category {
        let all = BuildCache ?? []
        return Category(
            total: all.filter { $0.Shared != true }.reduce(0) { $0 + max(0, $1.Size ?? 0) },
            reclaimable: all.filter { $0.InUse != true && $0.Shared != true }.reduce(0) { $0 + max(0, $1.Size ?? 0) },
            count: all.count
        )
    }
}

public struct PruneReport: Decodable, Sendable {
    public let SpaceReclaimed: Int64?
}

// MARK: - Events

public struct DockerEvent: Decodable, Sendable {
    public struct ActorInfo: Decodable, Sendable {
        public let ID: String?
        public let Attributes: [String: String]?
    }
    public let `Type`: String?
    public let Action: String?
    public let Actor: ActorInfo?
}

// MARK: - Dates

public enum DockerDate {
    /// Parses RFC 3339 timestamps with any number of fractional digits
    /// (Docker emits nanoseconds, Foundation wants at most milliseconds).
    public static func parse(_ string: String) -> Date? {
        parse(Substring(string))
    }

    public static func parse(_ string: Substring) -> Date? {
        guard !string.hasPrefix("0001-01-01") else { return nil }
        var normalized = String(string)
        if let dot = normalized.firstIndex(of: ".") {
            let fractionStart = normalized.index(after: dot)
            let fractionEnd = normalized[fractionStart...].firstIndex { !$0.isNumber } ?? normalized.endIndex
            let millis = normalized[fractionStart..<fractionEnd].prefix(3)
            let padded = millis + String(repeating: "0", count: 3 - millis.count)
            normalized = normalized[..<dot] + "." + padded + normalized[fractionEnd...]
            return try? Date(normalized, strategy: withFraction)
        }
        return try? Date(normalized, strategy: .iso8601)
    }

    private static let withFraction = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
}
