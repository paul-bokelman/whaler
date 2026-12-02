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
                    // A plain row, not a Section header: inset lists pin
                    // section headers and draw a divider under the pinned one.
                    let expanded = expansion(for: group)
                    GroupHeader(group: group, isExpanded: expanded)
                        .padding(.top, group.id == groups.first?.id ? 0 : 10)
                        .listRowSeparator(.hidden)
                        .selectionDisabled()
                    if expanded.wrappedValue {
                        ForEach(group.containers) { ContainerRow(container: $0).tag($0.id).listRowSeparator(.hidden) }
                    }
                }
            }
        }
        .listStyle(.inset)
        .environment(\.defaultMinListRowHeight, 40)
        .scrollEdgeEffectStyle(.soft, for: .top)
        .safeAreaBar(edge: .top) {
            FilterBar(filter: $model.filter)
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

// MARK: - Filter

/// A light scope bar (like Finder's search scopes), aligned with the rows'
/// leading edge rather than a centered slab.
private struct FilterBar: View {
    @Binding var filter: ContainerFilter

    var body: some View {
        HStack(spacing: 2) {
            ForEach(ContainerFilter.allCases) { option in
                Toggle(option.title, isOn: Binding(
                    get: { filter == option },
                    set: { if $0 { filter = option } }
                ))
                .toggleStyle(.button)
            }
            Spacer(minLength: 0)
        }
        .buttonStyle(.accessoryBar)
        .controlSize(.small)
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Show")
    }
}

// MARK: - Rows

struct ContainerRow: View {
    let container: ContainerSummary

    @Environment(DockerStore.self) private var store
    @State private var hovering = false

    var body: some View {
        let pending = store.pending[container.id]
        let metrics = container.state == .running ? store.metrics(for: container.id) : nil
        HStack(spacing: 10) {
            HStack(spacing: 10) {
                StatusIndicator(container: container, pending: pending)
                    .help(container.status)

                VStack(alignment: .leading, spacing: 2) {
                    ContainerTitleLine(container: container, maxPorts: 2)
                    HStack(spacing: 4) {
                        Text(container.shortImage)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if let detail = pending?.progressLabel ?? container.age {
                            Text("·")
                            Text(detail)
                                .lineLimit(1)
                                .fixedSize()
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .help(container.status)
                }
            }
            // Cleanly stopped containers step back so running ones stand out.
            .opacity(isQuiet(pending) && !hovering ? 0.62 : 1)

            Spacer(minLength: 8)

            ZStack(alignment: .trailing) {
                if let metrics {
                    RowMetrics(metrics: metrics, hostMemory: store.engine?.MemTotal)
                        .opacity(hovering ? 0 : 1)
                }
                RowActions(container: container, pending: pending)
                    .opacity(hovering ? 1 : 0)
            }
            .animation(.easeOut(duration: 0.12), value: hovering)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(container.displayName), \(pending?.progressLabel ?? container.statusLabel)")
        .accessibilityValue(accessibilityValue(metrics))
    }

    private func isQuiet(_ pending: ContainerAction?) -> Bool {
        pending == nil && !container.state.isActive && container.severity == 0
    }

    private func accessibilityValue(_ metrics: ContainerMetrics?) -> String {
        var parts = [container.shortImage]
        if let age = container.age { parts.append(age) }
        if let metrics, metrics.isLive {
            parts.append("CPU \(Format.percent(metrics.cpu))")
            parts.append("memory \(Format.bytes(metrics.memory))")
        }
        return parts.joined(separator: ", ")
    }
}

/// The name, then up to `maxPorts` port chips and a "+n" for the rest.
/// Chips fold into the "+n" before the name truncates.
struct ContainerTitleLine: View {
    let container: ContainerSummary
    var maxPorts = 2
    var font: Font = .body.weight(.medium)

    var body: some View {
        let ports = container.publishedPorts
        ViewThatFits(in: .horizontal) {
            ForEach(Array(stride(from: min(maxPorts, ports.count), through: 1, by: -1)), id: \.self) { shown in
                line(ports: Array(ports.prefix(shown)), more: ports.count - shown)
            }
            // Last resort: the name truncates, and a "+n" still says there are ports.
            line(ports: [], more: ports.count)
        }
    }

    private func line(ports: [PortMapping], more: Int) -> some View {
        HStack(spacing: 6) {
            Text(container.displayName)
                .font(font)
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(1)
                .help(container.name)
            ForEach(ports, id: \.self) { PortChip(port: $0).fixedSize() }
            if more > 0 {
                Text("+\(more)")
                    .font(.caption2.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(Capsule().fill(Theme.track))
                    .fixedSize()
                    .help(container.publishedPorts.dropFirst(ports.count)
                        .map { ":\($0.publicPort ?? $0.privatePort)" }.joined(separator: "  "))
            }
        }
    }
}

/// Two fixed-width rows: CPU sparkline + %, memory bar + bytes. Observes
/// only this container's metrics.
struct RowMetrics: View {
    let metrics: ContainerMetrics
    let hostMemory: Int64?

    @Environment(\.backgroundProminence) private var prominence

    static let chartWidth: CGFloat = 56
    static let valueWidth: CGFloat = 54

    var body: some View {
        // On a selected (accent) row the data hues would vanish; go white.
        let selected = prominence == .increased
        let limit = metrics.memoryFraction(hostMemory: hostMemory)
        let share = hostMemory.flatMap { $0 > 0 ? Double(metrics.memory) / Double($0) : nil }
        Grid(horizontalSpacing: 6, verticalSpacing: 3) {
            GridRow {
                Sparkline(points: metrics.points, value: \.cpu, color: selected ? .white : Theme.cpu,
                          minimumTop: 100, lineWidth: 1.1)
                    .frame(width: Self.chartWidth, height: 14)
                    .opacity(metrics.points.count > 1 ? 1 : 0)
                LiveValue(text: metrics.isLive ? Format.percent(metrics.cpu) : "", width: Self.valueWidth, style: .primary)
            }
            GridRow {
                MicroBar(
                    fraction: metrics.isLive ? (limit ?? share) : nil,
                    tint: selected ? .white : limit.map(Theme.memoryTint) ?? Theme.memory.opacity(0.7),
                    height: 4
                )
                .frame(width: Self.chartWidth, height: 12)
                LiveValue(text: metrics.isLive ? Format.bytes(metrics.memory) : "", width: Self.valueWidth)
            }
        }
        .font(.caption)
        .help(help(limit: limit, share: share))
    }

    private func help(limit: Double?, share: Double?) -> String {
        guard metrics.isLive else { return "Waiting for stats" }
        let cpu = "CPU \(Format.percent(metrics.cpu)) (100% = one core)"
        let memory: String
        if let limit {
            memory = "Memory \(Format.bytes(metrics.memory)) of \(Format.bytes(metrics.memoryLimit)) limit (\(Int((limit * 100).rounded()))%)"
        } else if let share, let hostMemory {
            memory = "Memory \(Format.bytes(metrics.memory)), \(Format.percent(share * 100)) of \(Format.bytes(hostMemory)) VM memory (no limit set)"
        } else {
            memory = "Memory \(Format.bytes(metrics.memory))"
        }
        return cpu + "\n" + memory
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
    /// The members currently shown (may be filtered).
    let group: ContainerGroup
    var isExpanded: Binding<Bool>?
    @Environment(DockerStore.self) private var store
    @State private var hovering = false

    var body: some View {
        // The strip and count describe the whole project, not the filtered view.
        let full = store.groups.first { $0.id == group.id } ?? group
        HStack(spacing: 8) {
            if let isExpanded {
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(isExpanded.wrappedValue ? 90 : 0))
                    .frame(width: 10)
                    .accessibilityHidden(true)
            }
            Image(systemName: Self.symbol(for: full))
                .foregroundStyle(Self.tint(for: full))
                .frame(width: 16)
            Text(full.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
            StatusStrip(containers: full.containers, segmentWidth: 7, height: 5)
            Text("\(full.runningCount)/\(full.containers.count)")
                .font(.caption2)
                .monospacedDigit()
                .foregroundStyle(.tertiary)
            Spacer(minLength: 4)
            if full.project != nil, hovering {
                HStack(spacing: 0) {
                    if full.runningCount < full.containers.count {
                        headerButton("Start All", "play.fill") { store.perform(.start, onGroup: full) }
                    }
                    if full.runningCount > 0 {
                        headerButton("Stop All", "stop.fill") { store.perform(.stop, onGroup: full) }
                        headerButton("Restart All", "arrow.clockwise") { store.perform(.restart, onGroup: full) }
                    }
                }
                .transition(.opacity)
            }
        }
        .frame(minHeight: 22)
        .contentShape(Rectangle())
        .onTapGesture {
            guard let isExpanded else { return }
            withAnimation(.snappy(duration: 0.2)) { isExpanded.wrappedValue.toggle() }
        }
        .onHover { hovering = $0 }
        .accessibilityAddTraits(isExpanded == nil ? [] : .isButton)
        .accessibilityValue(isExpanded.map { $0.wrappedValue ? "expanded" : "collapsed" } ?? "")
        .contextMenu { GroupMenu(group: full) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(full.title), \(full.runningCount) of \(full.containers.count) running")
    }

    static func symbol(for group: ContainerGroup) -> String {
        let active = group.containers.contains { $0.state.isActive }
        if group.project == nil { return active ? "shippingbox.fill" : "shippingbox" }
        return active ? "square.stack.3d.down.right.fill" : "square.stack.3d.down.right"
    }

    /// The worst member's status color; plain secondary when all are cleanly stopped.
    static func tint(for group: ContainerGroup) -> Color {
        guard let worst = group.worst, worst.state.isActive || worst.severity > 0 else { return .secondary }
        return worst.statusColor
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
                    Button { store.open(port: published) } label: { Label { Text(verbatim: "Open localhost:" + String(published)) } icon: { Image(systemName: "safari") } }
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
