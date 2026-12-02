import Foundation

/// Typed access to the Docker Engine API over a Unix socket.
/// Paths are unversioned, so the engine answers with its own API version.
public final class DockerClient: Sendable {
    public let transport: DockerTransport

    public init(socketPath: String) {
        transport = DockerTransport(socketPath: socketPath)
    }

    public var socketPath: String { transport.socketPath }

    // MARK: Engine

    public func ping(timeout: TimeInterval = 3) async throws {
        try await transport.send(DockerRequest(path: "/_ping", timeout: timeout))
    }

    public func info() async throws -> EngineInfo {
        try await get("/info")
    }

    /// Engine events (containers, images, volumes) until the engine goes away.
    public func events() -> AsyncThrowingStream<DockerEvent, Error> {
        let filters = #"{"type":["container","image","volume"]}"#
        return jsonLines(DockerRequest(path: "/events" + query(["filters": filters]), timeout: nil)) { (event: DockerEvent) in event }
    }

    // MARK: Containers

    public func containers() async throws -> [ContainerSummary] {
        try await get("/containers/json" + query(["all": "true"]))
    }

    public func inspect(_ id: String) async throws -> ContainerDetail {
        try await get("/containers/\(escape(id))/json")
    }

    public func start(_ id: String) async throws { try await post("/containers/\(escape(id))/start") }
    public func stop(_ id: String) async throws { try await post("/containers/\(escape(id))/stop", timeout: 90) }
    public func restart(_ id: String) async throws { try await post("/containers/\(escape(id))/restart", timeout: 90) }
    public func pause(_ id: String) async throws { try await post("/containers/\(escape(id))/pause") }
    public func unpause(_ id: String) async throws { try await post("/containers/\(escape(id))/unpause") }
    public func kill(_ id: String) async throws { try await post("/containers/\(escape(id))/kill") }

    public func remove(_ id: String, force: Bool = false, volumes: Bool = false) async throws {
        try await transport.send(DockerRequest(
            method: "DELETE",
            path: "/containers/\(escape(id))" + query(["force": "\(force)", "v": "\(volumes)"])
        ))
    }

    /// Batches of log lines: the last `tail` lines, then new ones as they're written.
    public func logs(_ id: String, tail: Int = 1000, follow: Bool = true, tty: Bool? = nil) -> AsyncThrowingStream<[LogLine], Error> {
        let request = DockerRequest(
            path: "/containers/\(escape(id))/logs" + query([
                "stdout": "true", "stderr": "true", "timestamps": "true",
                "follow": "\(follow)", "tail": "\(tail)",
            ]),
            timeout: nil
        )
        let bytes = transport.stream(request)
        let (stream, continuation) = AsyncThrowingStream<[LogLine], Error>.makeStream()
        let task = Task {
            var demuxer = LogDemuxer(framing: tty.map { $0 ? .raw : .multiplexed } ?? .detect, timestamps: true)
            do {
                for try await chunk in bytes {
                    let lines = demuxer.feed(chunk)
                    if !lines.isEmpty { continuation.yield(lines) }
                }
                let rest = demuxer.flush()
                if !rest.isEmpty { continuation.yield(rest) }
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
        }
        continuation.onTermination = { _ in task.cancel() }
        return stream
    }

    /// Roughly one sample a second while the container runs.
    public func stats(_ id: String) -> AsyncThrowingStream<StatsSample, Error> {
        jsonLines(DockerRequest(path: "/containers/\(escape(id))/stats" + query(["stream": "true"]), timeout: nil)) { (raw: RawStats) in
            StatsSample(raw: raw)
        }
    }

    // MARK: Images & volumes

    public func images() async throws -> [ImageSummary] {
        try await get("/images/json")
    }

    public func removeImage(_ id: String, force: Bool = false) async throws {
        try await transport.send(DockerRequest(method: "DELETE", path: "/images/\(escape(id))" + query(["force": "\(force)"])))
    }

    public func volumes() async throws -> [Volume] {
        let list: VolumeList = try await get("/volumes")
        return list.Volumes ?? []
    }

    public func removeVolume(_ name: String) async throws {
        try await transport.send(DockerRequest(method: "DELETE", path: "/volumes/\(escape(name))"))
    }

    public func diskUsage() async throws -> DiskUsage {
        try await get("/system/df", timeout: 120)
    }

    public enum PruneTarget: Sendable {
        case stoppedContainers
        /// Every image no container uses, not only dangling ones.
        case unusedImages
        case buildCache
        /// Anonymous volumes no container uses. Named volumes (databases…) are kept.
        case anonymousVolumes
    }

    /// Returns bytes reclaimed.
    public func prune(_ target: PruneTarget) async throws -> Int64 {
        let path = switch target {
        case .stoppedContainers: "/containers/prune"
        case .unusedImages: "/images/prune" + query(["filters": #"{"dangling":["false"]}"#])
        case .buildCache: "/build/prune" + query(["all": "true"])
        case .anonymousVolumes: "/volumes/prune"
        }
        let data = try await transport.send(DockerRequest(method: "POST", path: path, timeout: 600))
        return (try? JSONDecoder().decode(PruneReport.self, from: data).SpaceReclaimed) ?? 0
    }

    // MARK: - Plumbing

    private func get<T: Decodable>(_ path: String, timeout: TimeInterval = 30) async throws -> T {
        let data = try await transport.send(DockerRequest(path: path, timeout: timeout))
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw DockerError.malformedResponse("\(T.self): \(error.localizedDescription)")
        }
    }

    private func post(_ path: String, timeout: TimeInterval = 30) async throws {
        try await transport.send(DockerRequest(method: "POST", path: path, timeout: timeout))
    }

    private func jsonLines<Raw: Decodable & SendableMetatype, Value: Sendable>(
        _ request: DockerRequest,
        transform: @escaping @Sendable (Raw) -> Value
    ) -> AsyncThrowingStream<Value, Error> {
        let bytes = transport.stream(request)
        let (stream, continuation) = AsyncThrowingStream<Value, Error>.makeStream()
        let task = Task {
            var splitter = LineSplitter()
            let decoder = JSONDecoder()
            do {
                for try await chunk in bytes {
                    for line in splitter.feed(chunk) where !line.isEmpty {
                        if let raw = try? decoder.decode(Raw.self, from: line) {
                            continuation.yield(transform(raw))
                        }
                    }
                }
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
        }
        continuation.onTermination = { _ in task.cancel() }
        return stream
    }

    private static let unreserved = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")

    private func escape(_ component: String) -> String {
        component.addingPercentEncoding(withAllowedCharacters: Self.unreserved) ?? component
    }

    private func query(_ items: KeyValuePairs<String, String>) -> String {
        "?" + items.map { "\(escape($0.key))=\(escape($0.value))" }.joined(separator: "&")
    }
}
