import SwiftUI
import WhalerCore

struct MenuBarLabel: View {
    let store: DockerStore

    var body: some View {
        Image(nsImage: WhaleMark.menuBarImage(
            count: nil,
            dimmed: !store.isConnected
        ))
    }
}

struct MenuBarView: View {
    @Environment(DockerStore.self) private var store
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @State private var showStopped = false
    @State private var contentHeight: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if store.isConnected {
                ScrollView {
                    content
                        .onGeometryChange(for: CGFloat.self, of: \.size.height) { contentHeight = $0 }
                }
                .frame(height: min(max(contentHeight, 60), 460))
                .scrollBounceBehavior(.basedOnSize)
            } else {
                offline
            }
            Divider()
            footer
        }
        .frame(width: 360)
        .background(VisibilityReporter { store.setSurface("menu", visible: $0) })
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 10) {
            WhaleBadge(size: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text("Whaler")
                    .font(.headline)
                    .fontDesign(.rounded)
                HStack(spacing: 5) {
                    Circle().fill(engineColor).frame(width: 6, height: 6)
                    Text(engineLine)
                        .lineLimit(1)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            if store.isConnected, let engine = store.engine {
                VStack(alignment: .trailing, spacing: 5) {
                    if let cores = engine.NCPU, cores > 0 {
                        HeaderMeter(
                            label: "CPU",
                            fraction: store.totalCPU / Double(cores * 100),
                            value: Format.percent(store.totalCPU),
                            tint: Theme.cpu,
                            help: "Containers use \(Format.percent(store.totalCPU)) of \(cores * 100)% (\(cores) cores)"
                        )
                    }
                    if let total = engine.MemTotal, total > 0 {
                        HeaderMeter(
                            label: "Mem",
                            fraction: Double(store.totalMemory) / Double(total),
                            value: Format.bytes(store.totalMemory),
                            tint: Theme.memory,
                            help: "Containers use \(Format.bytes(store.totalMemory)) of \(Format.bytes(total)) VM memory"
                        )
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private var engineColor: Color {
        if store.engineTask != nil { return Theme.inFlight }
        switch store.connection {
        case .connected: return Theme.running
        case .connecting: return Theme.inFlight
        case .disconnected: return Theme.failure
        }
    }

    private var engineLine: String {
        if store.engineTask == .starting { return "Starting Colima…" }
        if store.engineTask == .stopping { return "Stopping Colima…" }
        switch store.connection {
        case .connected: return "\(store.endpoint?.name ?? "Docker") · \(store.runningCount) running"
        case .connecting: return "Connecting…"
        case .disconnected: return "Engine offline"
        }
    }

    // MARK: Content

    private var content: some View {
        let active = store.groups.compactMap { group -> ContainerGroup? in
            let running = group.containers.filter { $0.state.isActive }
            return running.isEmpty ? nil : ContainerGroup(id: group.id, project: group.project, containers: running)
        }
        // Whole projects that are down, plus each stopped standalone container.
        let idle = store.groups.flatMap { group -> [ContainerGroup] in
            if group.project != nil {
                return group.containers.contains { $0.state.isActive } ? [] : [group]
            }
            return group.containers.filter { !$0.state.isActive }
                .map { ContainerGroup(id: $0.id, project: nil, containers: [$0]) }
        }

        return VStack(alignment: .leading, spacing: 12) {
            if active.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "moon.zzz").foregroundStyle(.secondary)
                    Text("Nothing running").foregroundStyle(.secondary)
                }
                .font(.callout)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 6)
            }
            ForEach(active) { group in
                MenuGroupSection(group: group, full: store.groups.first { $0.id == group.id } ?? group,
                                 memoryScale: memoryScale)
            }
            if !idle.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Button {
                        withAnimation(.snappy(duration: 0.2)) { showStopped.toggle() }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.bold))
                                .rotationEffect(.degrees(showStopped ? 90 : 0))
                            Text("Stopped")
                            Text("\(idle.count)").monospacedDigit().foregroundStyle(.tertiary)
                            Spacer()
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if showStopped {
                        ForEach(idle) { group in
                            if group.project != nil {
                                MenuStoppedRow(title: group.title, help: "Start all of \(group.title)") {
                                    Image(systemName: "square.stack.3d.down.right")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(GroupHeader.tint(for: group))
                                } detail: {
                                    StatusStrip(containers: group.containers, segmentWidth: 5, height: 4)
                                } start: {
                                    store.perform(.start, onGroup: group)
                                }
                            } else {
                                ForEach(group.containers) { container in
                                    MenuStoppedRow(title: container.name, help: container.status) {
                                        StatusIndicator(container: container, pending: store.pending[container.id], size: 10)
                                    } detail: {
                                        Text(container.age ?? "")
                                            .font(.caption)
                                            .foregroundStyle(.tertiary)
                                            .monospacedDigit()
                                    } start: {
                                        store.perform(.start, on: [container.id])
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        .padding(12)
    }

    /// One memory scale for every row, so bars compare at a glance: the
    /// biggest container rounded up to a nice number, never below 512 MB.
    private var memoryScale: Double {
        let largest = store.containers
            .filter { $0.state == .running }
            .map { Double(store.metrics(for: $0.id).memory) }
            .max() ?? 0
        return max(512 * 1024 * 1024, Sparkline.niceCeiling(largest))
    }

    private var offline: some View {
        VStack(spacing: 10) {
            Text(store.connection == .connecting ? "Looking for Docker…" : "No container engine is running.")
                .font(.callout)
                .foregroundStyle(.secondary)
            if EngineControl.hasColima {
                Button {
                    store.startColima()
                } label: {
                    Label(store.engineTask == .starting ? "Starting Colima…" : "Start Colima", systemImage: "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .disabled(store.engineTask != nil)
            } else if EngineControl.dockerDesktopURL != nil {
                Button("Open Docker Desktop") { EngineControl.openDockerDesktop() }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity)
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 4) {
            Button {
                openMainWindow()
            } label: {
                Label("Open Whaler", systemImage: "macwindow")
            }
            .keyboardShortcut("o")
            Spacer()
            if store.endpoint?.name == "Colima", store.isConnected {
                Button("Stop Colima", systemImage: "power") { store.stopColima() }
                    .labelStyle(.iconOnly)
                    .help("Stop the Colima VM")
                    .disabled(store.engineTask != nil)
            }
            Button("Settings", systemImage: "gearshape") {
                AppPresence.showSettings(using: openSettings)
            }
            .labelStyle(.iconOnly)
            .keyboardShortcut(",")
            .help("Settings")
            Button("Quit Whaler", systemImage: "xmark.circle") { NSApp.terminate(nil) }
                .labelStyle(.iconOnly)
                .keyboardShortcut("q")
                .help("Quit Whaler")
        }
        .buttonStyle(.borderless)
        .controlSize(.regular)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    private func openMainWindow() {
        openWindow(id: "main")
        NSApp.activate()
    }
}

/// A labelled thin capacity bar for the header.
private struct HeaderMeter: View {
    let label: String
    let fraction: Double
    let value: String
    let tint: Color
    let help: String

    var body: some View {
        HStack(spacing: 6) {
            Text(label)
                .foregroundStyle(.secondary)
                .frame(width: 26, alignment: .leading)
            MicroBar(fraction: fraction, tint: tint, height: 4)
                .frame(width: 52)
            LiveValue(text: value, width: 50, style: .primary)
        }
        .font(.caption2)
        .help(help)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label == "Mem" ? "Memory" : label)
        .accessibilityValue(help)
    }
}

private struct MenuGroupSection: View {
    let group: ContainerGroup
    let full: ContainerGroup
    let memoryScale: Double
    @Environment(DockerStore.self) private var store
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 7) {
                Text(group.title.uppercased())
                    .font(.caption2.weight(.semibold))
                    .tracking(0.5)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                StatusStrip(containers: full.containers, segmentWidth: 5, height: 4)
                Text("\(full.runningCount)/\(full.containers.count)")
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
                Spacer(minLength: 4)
                if group.project != nil {
                    HStack(spacing: 0) {
                        Button("Restart All", systemImage: "arrow.clockwise") { store.perform(.restart, onGroup: full) }
                        Button("Stop All", systemImage: "stop.fill") { store.perform(.stop, onGroup: full) }
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .opacity(hovering ? 1 : 0)
                }
            }
            .padding(.horizontal, 6)
            .frame(height: 20)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("\(group.title), \(full.runningCount) of \(full.containers.count) running")

            ForEach(group.containers) { container in
                MenuContainerRow(container: container, memoryScale: memoryScale)
            }
        }
        .onHover { hovering = $0 }
    }
}

private struct MenuContainerRow: View {
    let container: ContainerSummary
    let memoryScale: Double
    @Environment(DockerStore.self) private var store
    @Environment(\.openWindow) private var openWindow
    @State private var hovering = false

    var body: some View {
        let pending = store.pending[container.id]
        HStack(spacing: 8) {
            StatusIndicator(container: container, pending: pending, size: 10)
                .help(container.status)
            ContainerTitleLine(container: container, maxPorts: 1, font: .callout)
            Spacer(minLength: 6)
            ZStack(alignment: .trailing) {
                if container.state == .running {
                    MenuRowMetrics(metrics: store.metrics(for: container.id), memoryScale: memoryScale,
                                   hostMemory: store.engine?.MemTotal)
                        .opacity(hovering ? 0 : 1)
                }
                HStack(spacing: 0) {
                    Button("Logs", systemImage: "text.alignleft") {
                        WindowModel.shared.show(container: container.id, tab: .logs)
                        openWindow(id: "main")
                        NSApp.activate()
                    }
                    Button("Restart", systemImage: "arrow.clockwise") { store.perform(.restart, on: [container.id]) }
                    Button("Stop", systemImage: "stop.fill") { store.perform(.stop, on: [container.id]) }
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .opacity(hovering ? 1 : 0)
                .disabled(pending != nil)
            }
            .fixedSize()
        }
        .padding(.horizontal, 6)
        .frame(height: 26)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(hovering ? Color.primary.opacity(0.06) : .clear))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(container.displayName), \(pending?.progressLabel ?? container.statusLabel)")
    }
}

/// CPU sparkline + %, then a memory bar; every row shares both scales.
private struct MenuRowMetrics: View {
    let metrics: ContainerMetrics
    let memoryScale: Double
    let hostMemory: Int64?

    var body: some View {
        let limit = metrics.memoryFraction(hostMemory: hostMemory)
        HStack(spacing: 6) {
            Sparkline(points: metrics.points, value: \.cpu, color: Theme.cpu, minimumTop: 100, lineWidth: 1)
                .frame(width: 40, height: 14)
                .opacity(metrics.points.count > 1 ? 1 : 0)
            LiveValue(text: metrics.isLive ? Format.percent(metrics.cpu) : "", width: 38, style: .primary)
            // Same scale for all rows; turns orange/red only near a real limit.
            MicroBar(
                fraction: metrics.isLive ? Double(metrics.memory) / memoryScale : nil,
                tint: limit.map(Theme.memoryTint) ?? Theme.memory,
                height: 4
            )
            .frame(width: 28)
            .padding(.leading, 2)
        }
        .font(.caption)
        .help(help(limit: limit))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Usage")
        .accessibilityValue(metrics.isLive ? "CPU \(Format.percent(metrics.cpu)), memory \(Format.bytes(metrics.memory))" : "No stats yet")
    }

    private func help(limit: Double?) -> String {
        guard metrics.isLive else { return "Waiting for stats" }
        var memory = "Memory \(Format.bytes(metrics.memory))"
        if let limit { memory += " of \(Format.bytes(metrics.memoryLimit)) limit (\(Int((limit * 100).rounded()))%)" }
        return "CPU \(Format.percent(metrics.cpu))\n\(memory)\nBar scale: \(Format.bytes(Int64(memoryScale)))"
    }
}

private struct MenuStoppedRow<Leading: View, Detail: View>: View {
    let title: String
    let help: String
    @ViewBuilder var leading: Leading
    @ViewBuilder var detail: Detail
    let start: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 8) {
            leading
                .frame(width: 14)
            Text(title)
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(1)
            detail
                .fixedSize()
            Spacer(minLength: 4)
            Button("Start", systemImage: "play.fill", action: start)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .opacity(hovering ? 1 : 0.35)
        }
        .font(.callout)
        .padding(.horizontal, 6)
        .frame(height: 24)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(hovering ? Color.primary.opacity(0.06) : .clear))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .help(help)
    }
}
