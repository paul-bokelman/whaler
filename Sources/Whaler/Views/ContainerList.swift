import SwiftUI
import WhalerCore

struct ContainerListView: View {
    /// When set, only this compose project is shown.
    let project: String?

    @Environment(DockerStore.self) private var store
    @Bindable private var model = WindowModel.shared

    var body: some View {
        let groups = visibleGroups
        List(selection: $model.containerSelection) {
            ForEach(groups) { group in
                if project != nil {
                    ForEach(group.containers) { ContainerRow(container: $0).tag($0.id).listRowSeparator(.hidden) }
                } else {
                    Section(isExpanded: expansion(for: group)) {
                        ForEach(group.containers) { ContainerRow(container: $0).tag($0.id).listRowSeparator(.hidden) }
                    } header: {
                        GroupHeader(group: group)
                    }
                    .listSectionSeparator(.hidden)
                }
            }
        }
        .listStyle(.inset)
        .environment(\.defaultMinListRowHeight, 34)
        .scrollEdgeEffectStyle(.hard, for: .top)
        .safeAreaBar(edge: .top) {
            Picker("Show", selection: $model.filter) {
                ForEach(ContainerFilter.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            .frame(maxWidth: 260)
            .padding(.vertical, 6)
        }
        .contextMenu(forSelectionType: String.self) { ids in
            ContainerMenu(ids: Array(ids))
        } primaryAction: { ids in
            if ids.count == 1 { model.detailTab = .logs }
        }
        .overlay {
            if groups.isEmpty { emptyState }
        }
        .animation(.snappy(duration: 0.2), value: groups.map(\.containers.count))
    }

    private var visibleGroups: [ContainerGroup] {
        let query = model.search.trimmingCharacters(in: .whitespaces).lowercased()
        return store.groups.compactMap { group in
            if let project, group.project != project { return nil }
            let members = group.containers.filter { container in
                switch model.filter {
                case .all: break
                case .running: guard container.state.isActive else { return false }
                case .stopped: guard !container.state.isActive else { return false }
                }
                guard !query.isEmpty else { return true }
                return container.name.lowercased().contains(query)
                    || container.image.lowercased().contains(query)
                    || (container.project?.lowercased().contains(query) ?? false)
            }
            return members.isEmpty ? nil : ContainerGroup(id: group.id, project: group.project, containers: members)
        }
    }

    private func expansion(for group: ContainerGroup) -> Binding<Bool> {
        Binding(
            get: { !model.collapsedGroups.contains(group.id) || !model.search.isEmpty },
            set: { expanded in
                if expanded { model.collapsedGroups.remove(group.id) } else { model.collapsedGroups.insert(group.id) }
            }
        )
    }

    @ViewBuilder private var emptyState: some View {
        if !model.search.isEmpty {
            ContentUnavailableView.search(text: model.search)
        } else if store.containers.isEmpty {
            WhaleEmptyState(title: "No containers yet", message: "Run something and it shows up here instantly.") {
                Button("Copy “docker run hello-world”") {
                    store.copy("docker run hello-world", label: "command")
                }
                .buttonStyle(.link)
            }
        } else {
            ContentUnavailableView(
                model.filter == .running ? "Nothing running" : "Nothing stopped",
                systemImage: model.filter == .running ? "moon.zzz" : "checkmark.circle",
                description: Text("Switch the filter to All to see every container.")
            )
        }
    }
}

// MARK: - Rows

struct ContainerRow: View {
    let container: ContainerSummary

    @Environment(DockerStore.self) private var store
    @State private var hovering = false

    var body: some View {
        let pending = store.pending[container.id]
        HStack(spacing: 10) {
            StatusIndicator(container: container, pending: pending)

            VStack(alignment: .leading, spacing: 2) {
                Text(container.displayName)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                    .help(container.name)
                HStack(spacing: 5) {
                    Text(container.shortImage)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .layoutPriority(-1)
                    Text("·")
                    Text(pending?.progressLabel ?? container.status)
                        .lineLimit(1)
                    ForEach(container.publishedPorts.prefix(2), id: \.self) { PortChip(port: $0) }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            ZStack(alignment: .trailing) {
                if container.state == .running {
                    RowMetrics(metrics: store.metrics(for: container.id))
                        .opacity(hovering ? 0 : 1)
                }
                RowActions(container: container, pending: pending)
                    .opacity(hovering ? 1 : 0)
            }
            .animation(.easeOut(duration: 0.12), value: hovering)
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(container.displayName), \(container.statusLabel)")
    }
}

/// Live CPU sparkline + numbers; observes only this container's metrics.
struct RowMetrics: View {
    let metrics: ContainerMetrics

    var body: some View {
        HStack(spacing: 8) {
            Sparkline(points: metrics.points, value: \.cpu, color: Theme.cpu, minimumTop: 100, lineWidth: 1.1)
                .frame(width: 46, height: 18)
                .opacity(metrics.points.count > 1 ? 1 : 0)
            VStack(alignment: .trailing, spacing: 0) {
                LiveValue(text: metrics.isLive ? Format.percent(metrics.cpu) : "", width: 52, style: .primary)
                LiveValue(text: metrics.isLive ? Format.bytes(metrics.memory) : "", width: 64)
                    .font(.caption)
            }
            .font(.callout)
        }
    }
}

struct RowActions: View {
    let container: ContainerSummary
    let pending: ContainerAction?
    @Environment(DockerStore.self) private var store

    var body: some View {
        HStack(spacing: 2) {
            if pending != nil {
                ProgressView().controlSize(.small).padding(.horizontal, 6)
            } else if container.state.isActive {
                iconButton(.stop)
                iconButton(.restart)
            } else {
                iconButton(.start)
            }
        }
    }

    private func iconButton(_ action: ContainerAction) -> some View {
        Button(action.title, systemImage: action.symbol) {
            store.perform(action, on: [container.id])
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .controlSize(.large)
        .frame(width: 28, height: 26)
        .help("\(action.title) \(container.displayName)")
    }
}

struct GroupHeader: View {
    let group: ContainerGroup
    @Environment(DockerStore.self) private var store
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: group.project == nil ? "shippingbox" : "square.stack.3d.down.right")
                .foregroundStyle(group.runningCount > 0 ? Theme.sky : .secondary)
            Text(group.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
            Text("\(group.runningCount)/\(group.containers.count)")
                .font(.caption2.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(Capsule().fill(.quaternary.opacity(0.7)))
            Spacer()
            if group.project != nil, hovering {
                HStack(spacing: 0) {
                    if group.runningCount < group.containers.count {
                        headerButton("Start All", "play.fill") { store.perform(.start, onGroup: group) }
                    }
                    if group.runningCount > 0 {
                        headerButton("Stop All", "stop.fill") { store.perform(.stop, onGroup: group) }
                        headerButton("Restart All", "arrow.clockwise") { store.perform(.restart, onGroup: group) }
                    }
                }
                .transition(.opacity)
            }
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .contextMenu { GroupMenu(group: group) }
    }

    private func headerButton(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(title, systemImage: symbol, action: action)
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .frame(width: 24)
            .help("\(title) in \(group.title)")
    }
}

// MARK: - Menus

struct ContainerMenu: View {
    let ids: [String]
    @Environment(DockerStore.self) private var store
    @Bindable private var model = WindowModel.shared

    var body: some View {
        let containers = ids.compactMap { store.container($0) }
        let anyActive = containers.contains { $0.state.isActive }
        let anyStopped = containers.contains { !$0.state.isActive }
        let anyPaused = containers.contains { $0.state == .paused }
        let anyRunning = containers.contains { $0.state == .running }

        Section {
            if anyStopped { item(.start) }
            if anyActive { item(.stop); item(.restart) }
            if anyRunning { item(.pause) }
            if anyPaused { item(.unpause) }
            if anyActive { item(.kill) }
        }
        if containers.count == 1, let container = containers.first {
            Section {
                Button("Show Logs", systemImage: "text.alignleft") { model.show(container: container.id, tab: .logs) }
                Button("Show Stats", systemImage: "waveform.path.ecg") { model.show(container: container.id, tab: .stats) }
                ForEach(container.publishedPorts.prefix(4), id: \.self) { port in
                    let published = port.publicPort ?? port.privatePort
                    Button("Open localhost:\(published)", systemImage: "safari") { store.open(port: published) }
                }
            }
            Section {
                Button("Copy Name", systemImage: "doc.on.doc") { store.copy(container.name, label: "name") }
                Button("Copy ID", systemImage: "number") { store.copy(container.id, label: "container ID") }
                Button("Copy “docker exec” Command", systemImage: "terminal") {
                    store.copy("docker exec -it \(container.name) sh", label: "command")
                }
            }
        }
        Section {
            Button("Remove…", systemImage: "trash", role: .destructive) { model.requestRemoval(ids) }
        }
    }

    private func item(_ action: ContainerAction) -> some View {
        Button(action.title, systemImage: action.symbol) { store.perform(action, on: ids) }
    }
}

struct GroupMenu: View {
    let group: ContainerGroup
    @Environment(DockerStore.self) private var store

    var body: some View {
        Section {
            if group.runningCount < group.containers.count {
                Button("Start All", systemImage: "play.fill") { store.perform(.start, onGroup: group) }
            }
            if group.runningCount > 0 {
                Button("Stop All", systemImage: "stop.fill") { store.perform(.stop, onGroup: group) }
                Button("Restart All", systemImage: "arrow.clockwise") { store.perform(.restart, onGroup: group) }
            }
        }
        if let directory = group.workingDirectory {
            Section {
                Button("Show in Finder", systemImage: "folder") {
                    NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: directory)
                }
                Button("Copy Project Path", systemImage: "doc.on.doc") { store.copy(directory, label: "path") }
            }
        }
    }
}
