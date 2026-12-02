import AppKit
import Foundation
import Observation
import WhalerCore

enum ContainerAction: String, Sendable, CaseIterable {
    case start, stop, restart, pause, unpause, kill, remove

    var title: String {
        switch self {
        case .start: "Start"
        case .stop: "Stop"
        case .restart: "Restart"
        case .pause: "Pause"
        case .unpause: "Resume"
        case .kill: "Kill"
        case .remove: "Remove"
        }
    }

    var symbol: String {
        switch self {
        case .start: "play.fill"
        case .stop: "stop.fill"
        case .restart: "arrow.clockwise"
        case .pause: "pause.fill"
        case .unpause: "playpause.fill"
        case .kill: "bolt.fill"
        case .remove: "trash"
        }
    }

    /// What the row shows while the action runs.
    var progressLabel: String {
        switch self {
        case .start: "Starting…"
        case .stop: "Stopping…"
        case .restart: "Restarting…"
        case .pause: "Pausing…"
        case .unpause: "Resuming…"
        case .kill: "Killing…"
        case .remove: "Removing…"
        }
    }

    func run(_ client: DockerClient, _ id: String) async throws {
        switch self {
        case .start: try await client.start(id)
        case .stop: try await client.stop(id)
        case .restart: try await client.restart(id)
        case .pause: try await client.pause(id)
        case .unpause: try await client.unpause(id)
        case .kill: try await client.kill(id)
        case .remove: try await client.remove(id, force: true)
        }
    }
}

struct Toast: Identifiable, Equatable {
    let id = UUID()
    let text: String
    let isError: Bool
}

/// The app's single source of truth: connection, containers, images,
/// volumes, and live stats while someone is looking.
@MainActor @Observable
final class DockerStore {
    static let shared = DockerStore()

    enum Connection: Equatable {
        case connecting
        case connected
        case disconnected(String)
    }

    enum EngineTask: Equatable { case starting, stopping }

    private(set) var connection: Connection = .connecting
    private(set) var endpoint: DockerEndpoint?
    private(set) var engine: EngineInfo?
    private(set) var engineTask: EngineTask?

    private(set) var containers: [ContainerSummary] = []
    private(set) var groups: [ContainerGroup] = []
    private(set) var images: [ImageSummary] = []
    private(set) var volumes: [Volume] = []
    private(set) var volumeUsage: [String: Volume.Usage] = [:]
    private(set) var hasLoadedImages = false
    private(set) var hasLoadedVolumes = false

    /// Containers with an action in flight, and which action.
    private(set) var pending: [String: ContainerAction] = [:]
    var toast: Toast?

    private(set) var client: DockerClient?

    @ObservationIgnored private var metricsByID: [String: ContainerMetrics] = [:]
    #if DEBUG
    @ObservationIgnored var fixture: Fixture?
    #endif
    @ObservationIgnored private var statsTasks: [String: (token: UUID, task: Task<Void, Never>)] = [:]
    @ObservationIgnored private var visibleSurfaces = Set<String>()
    @ObservationIgnored private var runTask: Task<Void, Never>?
    @ObservationIgnored private var pendingRefresh = Set<RefreshKind>()

    private enum RefreshKind { case containers, images, volumes }

    var isConnected: Bool { connection == .connected }
    var runningCount: Int { containers.count { $0.state == .running } }
    var stoppedCount: Int { containers.count - runningCount }

    var totalCPU: Double {
        containers.lazy.filter { $0.state == .running }.compactMap { self.metricsByID[$0.id]?.cpu }.reduce(0, +)
    }

    var totalMemory: Int64 {
        containers.lazy.filter { $0.state == .running }.compactMap { self.metricsByID[$0.id]?.memory }.reduce(0, +)
    }

    func container(_ id: String?) -> ContainerSummary? {
        guard let id else { return nil }
        return containers.first { $0.id == id }
    }

    /// Created on first use; observing it only redraws that container's views.
    func metrics(for id: String) -> ContainerMetrics {
        if let existing = metricsByID[id] { return existing }
        let metrics = ContainerMetrics()
        metricsByID[id] = metrics
        return metrics
    }

    // MARK: - Connection

    func start() {
        guard runTask == nil else { return }
        if ProcessInfo.processInfo.environment["WHALER_FORCE_STATS"] == "1" { visibleSurfaces.insert("debug") }
        runTask = Task { await runLoop() }
    }

    func reconnect() {
        runTask?.cancel()
        runTask = nil
        tearDown()
        connection = .connecting
        start()
    }

    private func runLoop() async {
        while !Task.isCancelled {
            guard let (client, endpoint) = await findEngine() else {
                if connection != .disconnected("No running engine") {
                    tearDown()
                    connection = .disconnected("No running engine")
                }
                try? await Task.sleep(for: .seconds(engineTask == nil ? 3 : 1))
                continue
            }

            self.client = client
            self.endpoint = endpoint
            engine = try? await client.info()
            connection = .connected
            await refreshEverything()
            applyLaunchSelection()

            // Safety net for the "Up 5 minutes" text; events cover real changes.
            let ticker = Task {
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(30))
                    await self.refresh(.containers)
                }
            }
            do {
                for try await event in client.events() { handle(event) }
            } catch {}
            ticker.cancel()
            if Task.isCancelled { break }

            tearDown()
            connection = .disconnected("Lost connection to \(endpoint.name)")
            try? await Task.sleep(for: .seconds(1))
        }
    }

    private func findEngine() async -> (DockerClient, DockerEndpoint)? {
        let override = UserDefaults.standard.string(forKey: "socketPath")
        for endpoint in SocketLocator.endpoints(override: override) {
            let client = DockerClient(socketPath: endpoint.path)
            if (try? await client.ping()) != nil { return (client, endpoint) }
        }
        return nil
    }

    private func tearDown() {
        client = nil
        for entry in statsTasks.values { entry.task.cancel() }
        statsTasks = [:]
        metricsByID.values.forEach { $0.pause() }
        containers = []
        groups = []
        images = []
        volumes = []
        pending = [:]
    }

    // MARK: - Engine

    func startColima() {
        guard engineTask == nil else { return }
        engineTask = .starting
        Task {
            do {
                try await EngineControl.startColima()
                reconnect()
            } catch {
                show(error.localizedDescription)
            }
            engineTask = nil
        }
    }

    func stopColima() {
        guard engineTask == nil else { return }
        engineTask = .stopping
        Task {
            do { try await EngineControl.stopColima() } catch { show(error.localizedDescription) }
            engineTask = nil
        }
    }

    // MARK: - Refreshing

    private func handle(_ event: DockerEvent) {
        let action = event.Action ?? ""
        switch event.Type {
        case "container":
            // Health checks fire exec_* events constantly; they change nothing we show.
            if action.hasPrefix("exec_") || ["top", "attach", "resize", "copy", "export", "commit", "archive-path", "extract-to-dir"].contains(action) { return }
            schedule(.containers)
            if action == "destroy" || action == "create" { schedule(.volumes) }
        case "image":
            schedule(.images)
        case "volume":
            schedule(.volumes)
        default:
            break
        }
    }

    /// Coalesces bursts of events (compose up fires dozens) into one fetch.
    private func schedule(_ kind: RefreshKind) {
        let idle = pendingRefresh.isEmpty
        pendingRefresh.insert(kind)
        guard idle else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(120))
            let kinds = pendingRefresh
            pendingRefresh = []
            for kind in kinds { await refresh(kind) }
        }
    }

    func refreshEverything() async {
        await refresh(.containers)
        await refresh(.images)
        await refresh(.volumes)
    }

    private func refresh(_ kind: RefreshKind) async {
        guard let client else { return }
        do {
            switch kind {
            case .containers:
                let fresh = try await client.containers()
                guard self.client === client else { return }
                if fresh != containers {
                    containers = fresh
                    groups = ContainerGroup.make(from: fresh)
                }
                let ids = Set(fresh.map(\.id))
                for id in metricsByID.keys where !ids.contains(id) { metricsByID[id] = nil }
                syncStats()
            case .images:
                let fresh = try await client.images()
                guard self.client === client else { return }
                if fresh != images { images = fresh }
                hasLoadedImages = true
            case .volumes:
                let fresh = try await client.volumes()
                guard self.client === client else { return }
                if fresh != volumes { volumes = fresh }
                hasLoadedVolumes = true
            }
        } catch {
            // The event stream notices real outages; one failed fetch isn't news.
        }
    }

    /// Sizes need `/system/df`, which is slow, so only on demand.
    func loadVolumeUsage() async {
        guard let client, let usage = try? await client.diskUsage() else { return }
        var sizes: [String: Volume.Usage] = [:]
        for volume in usage.Volumes ?? [] {
            if let data = volume.usage { sizes[volume.name] = data }
        }
        volumeUsage = sizes
    }

    // MARK: - Live stats

    /// Views report whether they're on screen; stats stream only while one is.
    func setSurface(_ name: String, visible: Bool) {
        let changed = visible ? visibleSurfaces.insert(name).inserted : visibleSurfaces.remove(name) != nil
        if changed { syncStats() }
    }

    private func syncStats() {
        let wanted: Set<String> = client != nil && !visibleSurfaces.isEmpty
            ? Set(containers.lazy.filter { $0.state == .running }.map(\.id))
            : []

        for (id, entry) in statsTasks where !wanted.contains(id) {
            entry.task.cancel()
            statsTasks[id] = nil
            metricsByID[id]?.pause()
        }

        guard let client else { return }
        for id in wanted where statsTasks[id] == nil {
            let metrics = metrics(for: id)
            let token = UUID()
            let task = Task {
                do {
                    for try await sample in client.stats(id) { metrics.record(sample) }
                } catch {}
                metrics.pause()
                if self.statsTasks[id]?.token == token { self.statsTasks[id] = nil }
            }
            statsTasks[id] = (token, task)
        }
    }

    // MARK: - Actions

    func perform(_ action: ContainerAction, on ids: [String]) {
        guard let client, !ids.isEmpty else { return }
        for id in ids { pending[id] = action }
        Task {
            let failures = await withTaskGroup(of: String?.self) { group in
                for id in ids {
                    group.addTask {
                        do {
                            try await action.run(client, id)
                            return nil
                        } catch {
                            return error.localizedDescription
                        }
                    }
                }
                var messages: [String] = []
                for await message in group { if let message { messages.append(message) } }
                return messages
            }
            await refresh(.containers)
            for id in ids { pending[id] = nil }
            if let first = failures.first {
                show(failures.count > 1 ? "\(first) (+\(failures.count - 1) more)" : first)
            }
        }
    }

    func perform(_ action: ContainerAction, onGroup group: ContainerGroup) {
        let ids: [String] = switch action {
        case .start: group.containers.filter { !$0.state.isActive }.map(\.id)
        case .stop, .restart: group.containers.filter { $0.state.isActive }.map(\.id)
        default: group.containers.map(\.id)
        }
        perform(action, on: ids)
    }

    func removeImage(_ id: String) async -> Bool {
        guard let client else { return false }
        do {
            try await client.removeImage(id)
            await refresh(.images)
            return true
        } catch {
            show(error.localizedDescription)
            return false
        }
    }

    func removeVolume(_ name: String) async -> Bool {
        guard let client else { return false }
        do {
            try await client.removeVolume(name)
            await refresh(.volumes)
            return true
        } catch {
            show(error.localizedDescription)
            return false
        }
    }

    func prune(_ target: DockerClient.PruneTarget) async -> Int64? {
        guard let client else { return nil }
        do {
            let reclaimed = try await client.prune(target)
            await refreshEverything()
            return reclaimed
        } catch {
            show(error.localizedDescription)
            return nil
        }
    }

    /// `WHALER_SELECT=<name> WHALER_TAB=stats` preselects a container; handy
    /// for screenshots and debugging.
    private func applyLaunchSelection() {
        let environment = ProcessInfo.processInfo.environment
        guard let name = environment["WHALER_SELECT"],
              let match = containers.first(where: { $0.name.contains(name) }) else { return }
        WindowModel.shared.show(container: match.id, tab: environment["WHALER_TAB"].flatMap(DetailTab.init(rawValue:)))
    }

    // MARK: - Loads for views

    func inspect(_ id: String) async throws -> ContainerDetail {
        #if DEBUG
        if let fixture { return try fixture.detail(for: id) }
        #endif
        guard let client else { throw DockerError.noEngine }
        return try await client.inspect(id)
    }

    func logs(_ id: String, tail: Int) -> AsyncThrowingStream<[LogLine], Error>? {
        #if DEBUG
        if let fixture { return fixture.logs(for: id) }
        #endif
        return client?.logs(id, tail: tail)
    }

    func diskUsage() async -> DiskUsage? {
        #if DEBUG
        if let fixture { return fixture.diskUsage }
        #endif
        return try? await client?.diskUsage()
    }

    // MARK: - Feedback

    func show(_ text: String, isError: Bool = true) {
        let toast = Toast(text: text, isError: isError)
        self.toast = toast
        Task {
            try? await Task.sleep(for: .seconds(isError ? 6 : 2.5))
            if self.toast?.id == toast.id { self.toast = nil }
        }
    }

    func copy(_ text: String, label: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        show("Copied \(label)", isError: false)
    }

    func open(port: Int) {
        guard let url = URL(string: "http://localhost:\(port)") else { return }
        NSWorkspace.shared.open(url)
    }
}

#if DEBUG
extension DockerStore {
    /// Fills the store with demo data (no engine) for offscreen snapshots.
    func loadFixture(_ fixture: Fixture) {
        self.fixture = fixture
        connection = .connected
        endpoint = DockerEndpoint(path: "~/.colima/default/docker.sock", name: "Colima")
        engine = fixture.engine
        containers = fixture.containers
        groups = ContainerGroup.make(from: fixture.containers)
        images = fixture.images
        volumes = fixture.volumes
        volumeUsage = fixture.volumeUsage
        hasLoadedImages = true
        hasLoadedVolumes = true
        for (id, samples) in fixture.samples {
            let metrics = metrics(for: id)
            metrics.reset()
            samples.forEach(metrics.record)
        }
    }
}
#endif
