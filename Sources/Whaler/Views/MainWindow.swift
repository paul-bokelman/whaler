import SwiftUI
import WhalerCore

struct MainWindow: View {
    @Environment(DockerStore.self) private var store
    @Bindable private var model = WindowModel.shared

    var body: some View {
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 190, ideal: 220, max: 300)
        } content: {
            Group {
                if store.isConnected {
                    switch model.sidebar {
                    case .containers: ContainerListView(project: nil)
                    case .project(let name): ContainerListView(project: name)
                    case .images: ImagesView()
                    case .volumes: VolumesView()
                    }
                } else {
                    EngineOfflineView()
                }
            }
            .navigationSplitViewColumnWidth(min: 360, ideal: 460, max: 700)
        } detail: {
            if store.isConnected {
                switch model.sidebar {
                case .containers, .project: ContainerDetailRouter()
                case .images: ImageDetailView()
                case .volumes: VolumeDetailView()
                }
            }
        }
        .navigationTitle(title)
        .navigationSubtitle(subtitle)
        .searchable(text: $model.search, placement: .toolbar, prompt: searchPrompt)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Clean Up", systemImage: "sparkles") { model.showCleanup = true }
                    .help("Reclaim disk space used by images, build cache and stopped containers")
                    .disabled(!store.isConnected)
            }
        }
        .overlay(alignment: .bottom) { ToastOverlay() }
        .sheet(isPresented: $model.showCleanup) { CleanupView() }
        .sheet(isPresented: $model.showPalette) { CommandPalette() }
        .removalConfirmation()
        .background(VisibilityReporter { store.setSurface("main", visible: $0) })
        .onAppear { NSApp.setActivationPolicy(.regular) }
        .onDisappear { NSApp.setActivationPolicy(.accessory) }
        .onChange(of: model.sidebar) { model.search = "" }
    }

    private var title: String {
        switch model.sidebar {
        case .containers: "Containers"
        case .project(let name): name
        case .images: "Images"
        case .volumes: "Volumes"
        }
    }

    private var subtitle: String {
        guard store.isConnected else { return "Offline" }
        switch model.sidebar {
        case .containers:
            return "\(store.runningCount) running · \(store.stoppedCount) stopped"
        case .project(let name):
            let group = store.groups.first { $0.project == name }
            return "\(group?.runningCount ?? 0) of \(group?.containers.count ?? 0) running"
        case .images:
            return Format.bytes(store.images.reduce(0) { $0 + $1.size }) + " in \(store.images.count) images"
        case .volumes:
            return "\(store.volumes.count) volumes"
        }
    }

    private var searchPrompt: String {
        switch model.sidebar {
        case .containers, .project: "Filter containers"
        case .images: "Filter images"
        case .volumes: "Filter volumes"
        }
    }
}

// MARK: - Sidebar

struct SidebarView: View {
    @Environment(DockerStore.self) private var store
    @Bindable private var model = WindowModel.shared

    var body: some View {
        List(selection: Binding<SidebarItem?>(get: { model.sidebar }, set: { if let item = $0 { model.sidebar = item } })) {
            Section {
                Label("Containers", systemImage: "shippingbox")
                    .badge(store.isConnected ? store.runningCount : 0)
                    .tag(SidebarItem.containers)
                Label("Images", systemImage: "square.stack.3d.up")
                    .badge(store.isConnected ? store.images.count : 0)
                    .tag(SidebarItem.images)
                Label("Volumes", systemImage: "externaldrive")
                    .badge(store.isConnected ? store.volumes.count : 0)
                    .tag(SidebarItem.volumes)
            }

            let projects = store.groups.filter { $0.project != nil }
            if !projects.isEmpty {
                Section("Compose Projects") {
                    ForEach(projects) { group in
                        Label {
                            HStack(spacing: 6) {
                                Text(group.title)
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                if group.containers.count <= 8 {
                                    StatusStrip(containers: group.containers, segmentWidth: 4, height: 9)
                                } else {
                                    Text("\(group.runningCount)/\(group.containers.count)")
                                        .font(.caption)
                                        .monospacedDigit()
                                        .foregroundStyle(.secondary)
                                }
                            }
                        } icon: {
                            Image(systemName: GroupHeader.symbol(for: group))
                                .foregroundStyle(GroupHeader.tint(for: group))
                        }
                        .accessibilityValue("\(group.runningCount) of \(group.containers.count) running")
                        .tag(SidebarItem.project(group.project ?? ""))
                        .contextMenu { GroupMenu(group: group) }
                    }
                }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack(spacing: 9) {
                WhaleBadge(size: 26)
                Text("Whaler")
                    .font(.title3.weight(.bold))
                    .fontDesign(.rounded)
                Spacer()
            }
            .padding(.horizontal, 18)
            .padding(.top, 2)
            .padding(.bottom, 8)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            EngineCard()
                .padding(10)
        }
    }
}

struct EngineCard: View {
    @Environment(DockerStore.self) private var store

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 9) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 7, height: 7)
                    .shadow(color: dotColor.opacity(0.6), radius: 3)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text(name)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if store.endpoint?.name == "Colima" || (!store.isConnected && EngineControl.hasColima) {
                    engineButton
                }
            }
            if store.isConnected, let engine = store.engine {
                VStack(spacing: 5) {
                    if let cores = engine.NCPU, cores > 0 {
                        EngineMeter(
                            label: "CPU",
                            fraction: store.totalCPU / Double(cores * 100),
                            value: Format.percent(store.totalCPU),
                            tint: Theme.cpu,
                            help: "Containers use \(Format.percent(store.totalCPU)) of \(cores * 100)% (\(cores) cores)"
                        )
                    }
                    if let total = engine.MemTotal, total > 0 {
                        EngineMeter(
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
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background {
            let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
            shape.fill(.background.secondary)
                .overlay(shape.strokeBorder(.separator, lineWidth: 0.5))
        }
        .help(cardHelp)
    }

    private var cardHelp: String {
        var lines = [store.endpoint?.path].compactMap { $0 }
        if let engine = store.engine, store.isConnected {
            let capacity = [engine.NCPU.map { "\($0) cores" }, engine.MemTotal.map { "\(Format.bytes($0)) memory" }].compactMap { $0 }
            if !capacity.isEmpty { lines.append(capacity.joined(separator: ", ")) }
        }
        return lines.joined(separator: "\n")
    }

    @ViewBuilder private var engineButton: some View {
        if store.engineTask != nil {
            ProgressView().controlSize(.small)
        } else if store.isConnected {
            Button("Stop Colima", systemImage: "stop.circle") { store.stopColima() }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Stop the Colima VM")
        } else {
            Button("Start Colima", systemImage: "play.circle.fill") { store.startColima() }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .foregroundStyle(Theme.sky)
                .help("Start the Colima VM")
        }
    }

    private var dotColor: Color {
        if store.engineTask != nil { return Theme.warning }
        return switch store.connection {
        case .connected: Theme.running
        case .connecting: Theme.warning
        case .disconnected: Theme.failure
        }
    }

    private var name: String {
        switch store.engineTask {
        case .starting: return "Starting Colima…"
        case .stopping: return "Stopping Colima…"
        case nil: break
        }
        return switch store.connection {
        case .connected: store.endpoint?.name ?? "Docker"
        case .connecting: "Connecting…"
        case .disconnected: "Engine offline"
        }
    }

    private var detail: String {
        guard store.isConnected, let engine = store.engine else { return "No Docker socket answering" }
        var parts: [String] = []
        if let version = engine.ServerVersion { parts.append("v\(version)") }
        if let cpus = engine.NCPU { parts.append("\(cpus) cores") }
        return parts.joined(separator: " · ")
    }
}

/// A labelled thin capacity bar for the engine card.
private struct EngineMeter: View {
    let label: String
    let fraction: Double
    let value: String
    let tint: Color
    let help: String

    var body: some View {
        HStack(spacing: 7) {
            Text(label)
                .foregroundStyle(.secondary)
                .frame(width: 26, alignment: .leading)
            MicroBar(fraction: fraction, tint: tint, height: 4)
            LiveValue(text: value, width: 50)
        }
        .font(.caption2)
        .help(help)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label == "Mem" ? "Memory" : label)
        .accessibilityValue(help)
    }
}

// MARK: - Offline

struct EngineOfflineView: View {
    @Environment(DockerStore.self) private var store

    var body: some View {
        if store.connection == .connecting {
            ProgressView("Looking for Docker…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            WhaleEmptyState(
                title: store.engineTask == .starting ? "Starting Colima…" : "Docker isn't running",
                message: store.engineTask == .starting
                    ? "The VM usually boots in 20–40 seconds. Whaler connects as soon as it's up."
                    : "Start a container engine and Whaler connects automatically."
            ) {
                VStack(spacing: 8) {
                    if EngineControl.hasColima {
                        Button {
                            store.startColima()
                        } label: {
                            Label("Start Colima", systemImage: "play.fill")
                                .frame(minWidth: 160)
                        }
                        .buttonStyle(.glassProminent)
                        .controlSize(.large)
                        .disabled(store.engineTask != nil)
                    }
                    if EngineControl.dockerDesktopURL != nil {
                        Button("Open Docker Desktop") { EngineControl.openDockerDesktop() }
                            .buttonStyle(.link)
                    }
                    if !EngineControl.hasColima && EngineControl.dockerDesktopURL == nil {
                        Text(verbatim: "brew install colima && colima start")
                            .font(.callout.monospaced())
                            .textSelection(.enabled)
                    }
                }
            }
        }
    }
}

// MARK: - Removal confirmation

private struct RemovalConfirmation: ViewModifier {
    @Environment(DockerStore.self) private var store
    @Bindable private var model = WindowModel.shared

    func body(content: Content) -> some View {
        content.confirmationDialog(
            title,
            isPresented: Binding(get: { !model.removalRequest.isEmpty }, set: { if !$0 { model.removalRequest = [] } }),
            titleVisibility: .visible
        ) {
            Button(model.removalRequest.count == 1 ? "Remove Container" : "Remove \(model.removalRequest.count) Containers", role: .destructive) {
                let ids = model.removalRequest
                model.containerSelection.subtract(ids)
                store.perform(.remove, on: ids)
                model.removalRequest = []
            }
            .keyboardShortcut(.defaultAction)
            Button("Cancel", role: .cancel) { model.removalRequest = [] }
        } message: {
            Text("Running containers are stopped first. Named volumes are kept.")
        }
    }

    private var title: String {
        if model.removalRequest.count == 1, let container = store.container(model.removalRequest.first) {
            return "Remove “\(container.name)”?"
        }
        return "Remove \(model.removalRequest.count) containers?"
    }
}

extension View {
    func removalConfirmation() -> some View { modifier(RemovalConfirmation()) }
}
