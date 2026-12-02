import SwiftUI
import WhalerCore

struct MenuBarLabel: View {
    let store: DockerStore

    var body: some View {
        Image(nsImage: WhaleMark.menuBarImage(
            count: store.isConnected && store.runningCount > 0 ? store.runningCount : nil,
            dimmed: !store.isConnected
        ))
    }
}

struct MenuBarView: View {
    @Environment(DockerStore.self) private var store
    @Environment(\.openWindow) private var openWindow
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
            if store.isConnected, store.runningCount > 0 {
                VStack(alignment: .trailing, spacing: 1) {
                    Text(Format.percent(store.totalCPU))
                        .font(.callout.weight(.semibold))
                    Text(Format.bytes(store.totalMemory))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .monospacedDigit()
                .help("Total CPU and memory of running containers")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private var engineColor: Color {
        if store.engineTask != nil { return Theme.warning }
        switch store.connection {
        case .connected: return Theme.running
        case .connecting: return Theme.warning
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
        let idle = store.groups.filter { group in !group.containers.contains { $0.state.isActive } }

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
                MenuGroupSection(group: group, full: store.groups.first { $0.id == group.id } ?? group)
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
                                MenuStoppedRow(title: group.title, symbol: "square.stack.3d.down.right", subtitle: "\(group.containers.count) containers") {
                                    store.perform(.start, onGroup: group)
                                }
                            } else {
                                ForEach(group.containers) { container in
                                    MenuStoppedRow(title: container.name, symbol: "shippingbox", subtitle: container.status) {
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
            SettingsLink {
                Label("Settings", systemImage: "gearshape")
            }
            .labelStyle(.iconOnly)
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

private struct MenuGroupSection: View {
    let group: ContainerGroup
    let full: ContainerGroup
    @Environment(DockerStore.self) private var store
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(group.title.uppercased())
                    .font(.caption2.weight(.semibold))
                    .tracking(0.5)
                    .foregroundStyle(.secondary)
                Text("\(full.runningCount)/\(full.containers.count)")
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
                Spacer()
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

            ForEach(group.containers) { container in
                MenuContainerRow(container: container)
            }
        }
        .onHover { hovering = $0 }
    }
}

private struct MenuContainerRow: View {
    let container: ContainerSummary
    @Environment(DockerStore.self) private var store
    @Environment(\.openWindow) private var openWindow
    @State private var hovering = false

    var body: some View {
        let pending = store.pending[container.id]
        HStack(spacing: 8) {
            StatusIndicator(container: container, pending: pending, size: 10)
            Text(container.displayName)
                .lineLimit(1)
                .help(container.name)
            if let port = container.publishedPorts.first {
                PortChip(port: port)
            }
            Spacer(minLength: 6)
            ZStack(alignment: .trailing) {
                MenuRowMetrics(metrics: store.metrics(for: container.id))
                    .opacity(hovering ? 0 : 1)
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
        }
        .font(.callout)
        .padding(.horizontal, 6)
        .frame(height: 26)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(hovering ? Color.primary.opacity(0.06) : .clear))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }
}

private struct MenuRowMetrics: View {
    let metrics: ContainerMetrics

    var body: some View {
        HStack(spacing: 6) {
            Sparkline(points: metrics.points, value: \.cpu, color: Theme.cpu, minimumTop: 100, lineWidth: 1)
                .frame(width: 34, height: 14)
                .opacity(metrics.points.count > 1 ? 1 : 0)
            LiveValue(text: metrics.isLive ? Format.percent(metrics.cpu) : "", width: 40, style: .primary)
            LiveValue(text: metrics.isLive ? Format.bytes(metrics.memory) : "", width: 58)
        }
        .font(.caption)
    }
}

private struct MenuStoppedRow: View {
    let title: String
    let symbol: String
    let subtitle: String
    let start: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .foregroundStyle(.secondary)
                .frame(width: 14)
            Text(title).lineLimit(1)
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
            Spacer()
            Button("Start", systemImage: "play.fill", action: start)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .opacity(hovering ? 1 : 0.35)
        }
        .font(.callout)
        .padding(.horizontal, 6)
        .frame(height: 24)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(hovering ? Color.primary.opacity(0.06) : .clear))
        .onHover { hovering = $0 }
    }
}
