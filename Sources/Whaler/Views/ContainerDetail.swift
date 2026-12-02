import SwiftUI
import WhalerCore

struct ContainerDetailRouter: View {
    @Environment(DockerStore.self) private var store
    @Bindable private var model = WindowModel.shared

    var body: some View {
        let selected = model.containerSelection.compactMap { store.container($0) }
        if selected.count == 1, let container = selected.first {
            ContainerDetailView(container: container)
                .id(container.id)
        } else if selected.count > 1 {
            MultiSelectionView(containers: selected)
        } else {
            WhaleEmptyState(title: "Pick a container", message: "Logs, live stats and configuration show up here.")
        }
    }
}

struct ContainerDetailView: View {
    let container: ContainerSummary

    @Environment(DockerStore.self) private var store
    @Bindable private var model = WindowModel.shared

    var body: some View {
        let pending = store.pending[container.id]
        VStack(spacing: 0) {
            header(pending: pending)
            Divider()
            Group {
                switch model.detailTab {
                case .logs: LogsView(container: container)
                case .stats: StatsView(container: container)
                case .inspect: InspectView(container: container)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .toolbar {
            ToolbarItemGroup {
                if container.state.isActive {
                    Button("Stop", systemImage: "stop.fill") { store.perform(.stop, on: [container.id]) }
                        .help("Stop (⌘.)")
                } else {
                    Button("Start", systemImage: "play.fill") { store.perform(.start, on: [container.id]) }
                        .help("Start (⌘↩)")
                }
                Button("Restart", systemImage: "arrow.clockwise") { store.perform(.restart, on: [container.id]) }
                    .help("Restart (⌘R)")
                    .disabled(!container.state.isActive)
            }
            ToolbarSpacer(.fixed)
            ToolbarItem {
                Menu("More", systemImage: "ellipsis") {
                    ContainerMenu(ids: [container.id])
                }
                .menuIndicator(.hidden)
            }
        }
        .disabled(pending != nil)
    }

    private func header(pending: ContainerAction?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                StatusIndicator(container: container, pending: pending, size: 15)
                VStack(alignment: .leading, spacing: 1) {
                    Text(container.displayName)
                        .font(.title3.weight(.semibold))
                        .lineLimit(1)
                        .textSelection(.enabled)
                    Text(container.image)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }
                Spacer(minLength: 12)
                StatusCapsule(container: container, pending: pending)
            }

            HStack(spacing: 6) {
                if let project = container.project {
                    InfoChip(symbol: "square.stack.3d.down.right", text: project)
                }
                InfoChip(symbol: "clock", text: container.status)
                ForEach(container.publishedPorts.prefix(6), id: \.self) { PortChip(port: $0) }
                Spacer(minLength: 0)
            }

            Picker("View", selection: $model.detailTab) {
                ForEach(DetailTab.allCases) { tab in
                    Label(tab.title, systemImage: tab.symbol).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 320)
        }
        .padding(.horizontal, 18)
        .padding(.top, 14)
        .padding(.bottom, 12)
    }
}

struct MultiSelectionView: View {
    let containers: [ContainerSummary]
    @Environment(DockerStore.self) private var store
    @Bindable private var model = WindowModel.shared

    var body: some View {
        let ids = containers.map(\.id)
        WhaleEmptyState(
            title: "\(containers.count) containers selected",
            message: "\(containers.count { $0.state == .running }) running · \(containers.count { $0.state != .running }) stopped"
        ) {
            HStack {
                Button("Start", systemImage: "play.fill") { store.perform(.start, on: ids) }
                Button("Stop", systemImage: "stop.fill") { store.perform(.stop, on: ids) }
                Button("Restart", systemImage: "arrow.clockwise") { store.perform(.restart, on: ids) }
                Button("Remove…", systemImage: "trash", role: .destructive) { model.requestRemoval(ids) }
            }
            .buttonStyle(.glass)
        }
    }
}

// MARK: - Stats

struct StatsView: View {
    let container: ContainerSummary
    @Environment(DockerStore.self) private var store

    var body: some View {
        if container.state != .running {
            WhaleEmptyState(title: "Not running", message: "Start the container to see live CPU, memory, network and disk activity.") {
                Button("Start", systemImage: "play.fill") { store.perform(.start, on: [container.id]) }
                    .buttonStyle(.glassProminent)
            }
        } else {
            StatsGrid(metrics: store.metrics(for: container.id), cores: store.engine?.NCPU ?? 1)
        }
    }
}

private struct StatsGrid: View {
    let metrics: ContainerMetrics
    let cores: Int

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 14)], spacing: 14) {
                StatCard(title: "CPU", symbol: "cpu", color: Theme.cpu,
                         value: metrics.isLive ? Format.percent(metrics.cpu) : "–",
                         detail: "of \(cores * 100)% · \(cores) cores") {
                    Sparkline(points: metrics.points, value: \.cpu, color: Theme.cpu, floor: 10, lineWidth: 1.6)
                }
                StatCard(title: "Memory", symbol: "memorychip", color: Theme.memory,
                         value: metrics.isLive ? Format.bytes(metrics.memory) : "–",
                         detail: metrics.memoryLimit > 0 ? "of \(Format.bytes(metrics.memoryLimit)) · \(Format.percent(Double(metrics.memory) / Double(metrics.memoryLimit) * 100))" : "") {
                    Sparkline(points: metrics.points, value: \.memory, color: Theme.memory, floor: 16 * 1024 * 1024, lineWidth: 1.6)
                }
                StatCard(title: "Network", symbol: "arrow.up.arrow.down", color: Theme.netIn,
                         value: "↓ \(Format.rate(metrics.rxRate))",
                         detail: "↑ \(Format.rate(metrics.txRate))") {
                    DualSparkline(points: metrics.points, first: \.rx, second: \.tx, colors: (Theme.netIn, Theme.netOut))
                }
                StatCard(title: "Disk I/O", symbol: "internaldrive", color: Theme.netOut,
                         value: "R \(Format.rate(metrics.readRate))",
                         detail: "W \(Format.rate(metrics.writeRate)) · \(metrics.pids) processes") {
                    DualSparkline(points: metrics.points, first: \.read, second: \.write, colors: (Theme.netIn, Theme.netOut))
                }
            }
            .padding(18)
            if !metrics.isLive {
                ProgressView("Waiting for the first sample…")
                    .controlSize(.small)
                    .padding()
            }
        }
    }
}

private struct StatCard<Chart: View>: View {
    let title: String
    let symbol: String
    let color: Color
    let value: String
    let detail: String
    @ViewBuilder var chart: Chart

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: symbol).foregroundStyle(color)
                Text(title).foregroundStyle(.secondary)
                Spacer()
            }
            .font(.subheadline.weight(.medium))

            VStack(alignment: .leading, spacing: 1) {
                Text(value)
                    .font(.title2.weight(.semibold))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
            }

            chart
                .frame(height: 72)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.background.secondary))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.separator.opacity(0.6), lineWidth: 0.5))
        .accessibilityElement(children: .combine)
    }
}

private struct DualSparkline: View {
    let points: [ContainerMetrics.Point]
    let first: KeyPath<ContainerMetrics.Point, Double>
    let second: KeyPath<ContainerMetrics.Point, Double>
    let colors: (Color, Color)

    var body: some View {
        let peak = points.map { max($0[keyPath: first], $0[keyPath: second]) }.max() ?? 0
        let top = Sparkline.niceCeiling(max(1024, peak * 1.15))
        ZStack {
            Sparkline(points: points, value: first, color: colors.0, floor: top, lineWidth: 1.4)
            Sparkline(points: points, value: second, color: colors.1, floor: top, lineWidth: 1.4)
        }
    }
}

// MARK: - Inspect

struct InspectView: View {
    let container: ContainerSummary
    @Environment(DockerStore.self) private var store
    @State private var detail: ContainerDetail?
    @State private var error: String?
    @State private var revealSecrets = false

    var body: some View {
        Group {
            if let detail {
                form(detail)
            } else if let error {
                ContentUnavailableView("Couldn't inspect", systemImage: "exclamationmark.triangle", description: Text(error))
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: "\(container.id)|\(container.state.rawValue)") {
            guard let client = store.client else { return }
            do {
                detail = try await client.inspect(container.id)
                error = nil
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func form(_ detail: ContainerDetail) -> some View {
        Form {
            Section("Overview") {
                row("ID", String(detail.Id.prefix(12)), copy: detail.Id)
                row("Image", detail.Config?.Image ?? container.image)
                if let command = commandLine(detail) { row("Command", command, monospaced: true) }
                if let dir = detail.Config?.WorkingDir, !dir.isEmpty { row("Working directory", dir, monospaced: true) }
                if let started = detail.State?.StartedAt.flatMap(DockerDate.parse), container.state.isActive {
                    LabeledContent("Started") { Text(started, format: .relative(presentation: .named)) }
                }
                if let finished = detail.State?.FinishedAt.flatMap(DockerDate.parse), !container.state.isActive {
                    LabeledContent("Stopped") { Text(finished, format: .relative(presentation: .named)) }
                }
                if let restart = detail.HostConfig?.RestartPolicy?.Name, !restart.isEmpty {
                    row("Restart policy", restart + ((detail.RestartCount ?? 0) > 0 ? " · restarted \(detail.RestartCount ?? 0)×" : ""))
                }
                if detail.State?.OOMKilled == true {
                    LabeledContent("Memory") { Text("Killed: out of memory").foregroundStyle(Theme.failure) }
                }
                if let health = detail.State?.Health?.Status {
                    row("Health", health.capitalized + ((detail.State?.Health?.FailingStreak ?? 0) > 0 ? " · \(detail.State?.Health?.FailingStreak ?? 0) failing" : ""))
                }
            }

            if !container.ports.isEmpty {
                Section("Ports") {
                    ForEach(container.publishedPorts, id: \.self) { port in
                        LabeledContent("\(port.privatePort)/\(port.type)") { PortChip(port: port) }
                    }
                    let unpublished = Set(container.ports.filter { $0.publicPort == nil }.map { "\($0.privatePort)/\($0.type)" })
                    if !unpublished.isEmpty {
                        row("Not published", unpublished.sorted().joined(separator: ", "))
                    }
                }
            }

            if let networks = detail.NetworkSettings?.Networks, !networks.isEmpty {
                Section("Networks") {
                    ForEach(networks.keys.sorted(), id: \.self) { name in
                        row(name, networks[name]?.IPAddress.flatMap { $0.isEmpty ? nil : $0 } ?? "—", monospaced: true)
                    }
                }
            }

            if let mounts = detail.Mounts, !mounts.isEmpty {
                Section("Mounts") {
                    ForEach(mounts, id: \.destination) { mount in
                        LabeledContent {
                            Text(mount.type == "volume" ? (mount.name ?? mount.source) : mount.source)
                                .font(.callout.monospaced())
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .textSelection(.enabled)
                        } label: {
                            HStack(spacing: 4) {
                                Text(mount.destination).font(.callout.monospaced())
                                if !mount.readWrite { Text("read-only").font(.caption2).foregroundStyle(.secondary) }
                            }
                        }
                    }
                }
            }

            if let env = detail.Config?.Env, !env.isEmpty {
                Section {
                    ForEach(env, id: \.self) { entry in
                        let parts = entry.split(separator: "=", maxSplits: 1).map(String.init)
                        let key = parts.first ?? entry
                        let value = parts.count > 1 ? parts[1] : ""
                        LabeledContent {
                            Text(isSecret(key) && !revealSecrets ? "••••••••" : value)
                                .font(.callout.monospaced())
                                .lineLimit(2)
                                .truncationMode(.middle)
                                .textSelection(.enabled)
                        } label: {
                            Text(key).font(.callout.monospaced())
                        }
                    }
                } header: {
                    HStack {
                        Text("Environment")
                        Spacer()
                        if env.contains(where: { isSecret(String($0.split(separator: "=").first ?? "")) }) {
                            Toggle("Reveal secrets", isOn: $revealSecrets)
                                .toggleStyle(.switch)
                                .controlSize(.mini)
                        }
                    }
                }
            }

            if !container.labels.isEmpty {
                Section("Labels") {
                    ForEach(container.labels.keys.sorted(), id: \.self) { key in
                        row(key, container.labels[key] ?? "", monospaced: true)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func row(_ label: String, _ value: String, monospaced: Bool = false, copy: String? = nil) -> some View {
        LabeledContent(label) {
            Text(value)
                .font(monospaced ? .callout.monospaced() : .callout)
                .lineLimit(3)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .contextMenu {
                    Button("Copy", systemImage: "doc.on.doc") { store.copy(copy ?? value, label: label) }
                }
        }
    }

    private func commandLine(_ detail: ContainerDetail) -> String? {
        let parts = (detail.Config?.Entrypoint ?? []) + (detail.Config?.Cmd ?? [])
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    private func isSecret(_ key: String) -> Bool {
        let upper = key.uppercased()
        return ["SECRET", "PASSWORD", "PASSWD", "TOKEN", "KEY", "CREDENTIAL", "PRIVATE", "AUTH"].contains { upper.contains($0) }
    }
}
