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
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 10) {
                    StatusIndicator(container: container, pending: pending, size: 22)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(container.displayName)
                            .font(.title3.weight(.semibold))
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .textSelection(.enabled)
                            .help(container.name)
                        subtitle(pending: pending)
                    }
                    .layoutPriority(1)
                    Spacer(minLength: 0)
                }

                if container.project != nil || !container.publishedPorts.isEmpty {
                    ChipFlow(spacing: 5) {
                        if let project = container.project {
                            InfoChip(symbol: "square.stack.3d.down.right", text: project)
                        }
                        ForEach(container.publishedPorts, id: \.self) { PortChip(port: $0) }
                    }
                    .padding(.leading, Self.textInset)
                }
            }

            Picker("View", selection: $model.detailTab) {
                ForEach(DetailTab.allCases) { tab in
                    Text(tab.title).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
        }
        .padding(.horizontal, 18)
        .padding(.top, 14)
        .padding(.bottom, 12)
    }

    /// Indicator frame (22 + 4) plus spacing: where the name starts.
    private static let textInset: CGFloat = 36

    /// "Healthy · up 2h · ghcr.io/acme/api:2.4.1": the state survives, the
    /// image gives way from the middle so its tag stays readable.
    private func subtitle(pending: ContainerAction?) -> some View {
        HStack(spacing: 0) {
            Text(pending?.progressLabel ?? container.stateSentence)
                .layoutPriority(1)
            Text(verbatim: "  ·  ")
                .foregroundStyle(.tertiary)
            Text(container.image)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .help(container.image)
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }
}

/// Chips that wrap onto a second line instead of clipping.
private struct ChipFlow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let frames = arrange(subviews, width: proposal.width ?? .infinity)
        let width = frames.map(\.maxX).max() ?? 0
        let height = frames.map(\.maxY).max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let frames = arrange(subviews, width: bounds.width)
        for (subview, frame) in zip(subviews, frames) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                          proposal: ProposedViewSize(frame.size))
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [CGRect] {
        var frames: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        for subview in subviews {
            var size = subview.sizeThatFits(.unspecified)
            size.width = min(size.width, width)
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return frames
    }
}

struct MultiSelectionView: View {
    let containers: [ContainerSummary]
    @Environment(DockerStore.self) private var store
    @Bindable private var model = WindowModel.shared

    var body: some View {
        let ids = containers.map(\.id)
        ContentUnavailableView {
            VStack(spacing: 16) {
                StatusStrip(containers: containers,
                            segmentWidth: min(16, max(4, 320 / CGFloat(max(1, containers.count)))),
                            height: 12)
                Text(verbatim: "\(containers.count) containers selected")
            }
        } description: {
            Text(verbatim: counts)
                .monospacedDigit()
        } actions: {
            HStack {
                Button("Start", systemImage: "play.fill") { store.perform(.start, on: ids) }
                Button("Stop", systemImage: "stop.fill") { store.perform(.stop, on: ids) }
                Button("Restart", systemImage: "arrow.clockwise") { store.perform(.restart, on: ids) }
                Button("Remove…", systemImage: "trash", role: .destructive) { model.requestRemoval(ids) }
            }
            .buttonStyle(.glass)
        }
    }

    /// "3 running · 1 paused · 2 stopped", skipping empty buckets.
    private var counts: String {
        let running = containers.count { $0.state == .running }
        let paused = containers.count { $0.state == .paused }
        let stopped = containers.count - running - paused
        return [(running, "running"), (paused, "paused"), (stopped, "stopped")]
            .filter { $0.0 > 0 }
            .map { "\($0.0) \($0.1)" }
            .joined(separator: " · ")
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
            StatsBoard(metrics: store.metrics(for: container.id),
                       cores: max(1, store.engine?.NCPU ?? 1),
                       hostMemory: store.engine?.MemTotal)
        }
    }
}

/// Small multiples: four cards stacked on one shared 90-second window, so
/// a spike in one lines up with the others. Hovering any chart scrubs all
/// of them to the same moment.
private struct StatsBoard: View {
    let metrics: ContainerMetrics
    let cores: Int
    let hostMemory: Int64?

    /// Pointer position across the shared window (0 = oldest, 1 = now).
    @State private var hover: Double?
    @State private var width: CGFloat = 0

    private static let padding: CGFloat = 18

    var body: some View {
        let wide = width >= 480
        let sample = hoveredSample
        let live = metrics.isLive || sample != nil

        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                cpuCard(sample: sample, live: live, wide: wide)
                memoryCard(sample: sample, live: live, wide: wide)
                networkCard(sample: sample, live: live, wide: wide)
                diskCard(sample: sample, live: live, wide: wide)
                timeAxis(wide: wide)
                if !metrics.isLive {
                    ProgressView("Waiting for the first sample…")
                        .controlSize(.small)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 8)
                }
            }
            .padding(Self.padding)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    // MARK: Cards

    private func cpuCard(sample: ContainerMetrics.Point?, live: Bool, wide: Bool) -> some View {
        let cpu = sample?.cpu ?? metrics.cpu
        let capacity = Double(cores * 100)
        let value = live ? Format.percent(cpu) : "–"
        let caption = cores == 1 ? "of 1 core" : "of \(cores) cores"
        return MetricCard(title: "CPU", symbol: "cpu", wide: wide, hover: $hover,
                          accessibilityValue: "\(value) \(caption)") {
            VStack(alignment: .leading, spacing: 6) {
                Headline(text: value)
                MicroBar(fraction: live ? cpu / capacity : nil, tint: Theme.cpu)
                Caption(text: caption)
            }
        } chart: {
            Sparkline(points: metrics.points, value: \.cpu, color: Theme.cpu,
                      minimumTop: 100, lineWidth: 1.5, reference: 100)
        }
    }

    private func memoryCard(sample: ContainerMetrics.Point?, live: Bool, wide: Bool) -> some View {
        let used = sample.map { Int64($0.memory) } ?? metrics.memory
        let limited = metrics.memoryFraction(hostMemory: hostMemory) != nil
        let limit = metrics.memoryLimit
        let value = live ? Format.bytes(used) : "–"
        let fraction: Double?
        let tint: Color
        let caption: String
        if limited, limit > 0 {
            let f = min(1, Double(used) / Double(limit))
            fraction = f
            tint = Theme.memoryTint(f)
            caption = "of \(Format.bytes(limit)) · \(Format.percent(f * 100))"
        } else if let hostMemory, hostMemory > 0 {
            let f = min(1, Double(used) / Double(hostMemory))
            fraction = f
            tint = Theme.memory
            caption = "no limit · \(Format.percent(f * 100)) of VM"
        } else {
            fraction = nil
            tint = Theme.memory
            caption = "no limit"
        }
        return MetricCard(title: "Memory", symbol: "memorychip", wide: wide, hover: $hover,
                          accessibilityValue: "\(value) \(caption)") {
            VStack(alignment: .leading, spacing: 6) {
                Headline(text: value)
                MicroBar(fraction: live ? fraction : nil, tint: tint)
                Caption(text: caption)
            }
        } chart: {
            Sparkline(points: metrics.points, value: \.memory, color: Theme.memory,
                      minimumTop: 64 * 1024 * 1024, lineWidth: 1.5,
                      reference: limited && limit > 0 ? Double(limit) : nil)
        }
    }

    private func networkCard(sample: ContainerMetrics.Point?, live: Bool, wide: Bool) -> some View {
        let rx = sample?.rx ?? metrics.rxRate
        let tx = sample?.tx ?? metrics.txRate
        let inText = live ? Self.rate(rx) : "–"
        let outText = live ? Self.rate(tx) : "–"
        return MetricCard(title: "Network", symbol: "network", wide: wide, hover: $hover,
                          accessibilityValue: "in \(inText), out \(outText)") {
            VStack(alignment: .leading, spacing: 4) {
                SeriesValue(color: Theme.netIn, label: "↓ In", value: inText)
                SeriesValue(color: Theme.netOut, label: "↑ Out", value: outText)
            }
        } chart: {
            MirroredSparkline(points: metrics.points, up: \.rx, down: \.tx,
                              colors: (Theme.netIn, Theme.netOut), lineWidth: 1.4)
        }
    }

    private func diskCard(sample: ContainerMetrics.Point?, live: Bool, wide: Bool) -> some View {
        let read = sample?.read ?? metrics.readRate
        let write = sample?.write ?? metrics.writeRate
        let readText = live ? Self.rate(read) : "–"
        let writeText = live ? Self.rate(write) : "–"
        let processes = metrics.pids == 1 ? "1 process" : "\(metrics.pids) processes"
        return MetricCard(title: "Disk", symbol: "internaldrive", wide: wide, hover: $hover,
                          accessibilityValue: "read \(readText), write \(writeText), \(processes)") {
            VStack(alignment: .leading, spacing: 4) {
                SeriesValue(color: Theme.netIn, label: "↓ Read", value: readText)
                SeriesValue(color: Theme.netOut, label: "↑ Write", value: writeText)
                if metrics.isLive {
                    Caption(text: processes)
                        .padding(.top, 2)
                }
            }
        } chart: {
            MirroredSparkline(points: metrics.points, up: \.read, down: \.write,
                              colors: (Theme.netIn, Theme.netOut), lineWidth: 1.4)
        }
    }

    /// "0 B/s" rather than "Zero bytes/s" or "0 bytes/s" next to "31 kB/s".
    private static func rate(_ bytesPerSecond: Double) -> String {
        bytesPerSecond < 1 ? "0 B/s" : Format.rate(bytesPerSecond)
    }

    // MARK: Shared time window

    /// The sample under the pointer, if it's over a part of the window
    /// that has data.
    private var hoveredSample: ContainerMetrics.Point? {
        guard let hover, !metrics.points.isEmpty else { return nil }
        let window = Sparkline.window(metrics.points)
        let time = window.lowerBound.addingTimeInterval(hover * window.upperBound.timeIntervalSince(window.lowerBound))
        guard let first = metrics.points.first, time >= first.time.addingTimeInterval(-1) else { return nil }
        return metrics.points.min { abs($0.time.timeIntervalSince(time)) < abs($1.time.timeIntervalSince(time)) }
    }

    /// "90 s ago … now" under the charts' column; while scrubbing, the
    /// moment under the pointer.
    private func timeAxis(wide: Bool) -> some View {
        let span = Double(ContainerMetrics.capacity)
        return HStack {
            Text(verbatim: "\(Int(span)) s ago")
            Spacer()
            Text("now")
        }
        .overlay {
            if let hover {
                GeometryReader { proxy in
                    let seconds = Int(((1 - hover) * (span - 1)).rounded())
                    Text(verbatim: seconds == 0 ? "now" : "\(seconds) s ago")
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 5)
                        .background(Capsule().fill(.background))
                        .fixedSize()
                        .position(x: min(max(hover * proxy.size.width, 28), proxy.size.width - 28),
                                  y: proxy.size.height / 2)
                }
            }
        }
        .font(.caption2)
        .foregroundStyle(.tertiary)
        .monospacedDigit()
        .padding(.leading, StatsBoardLayout.padding + (wide ? StatsBoardLayout.summaryWidth + StatsBoardLayout.summaryGap : 0))
        .padding(.trailing, StatsBoardLayout.padding)
        .accessibilityHidden(true)
    }
}

/// One small multiple: a summary column (title, number, visual) next to
/// its chart when there's room, above it when there isn't.
private struct MetricCard<Summary: View, Plot: View>: View {
    let title: String
    let symbol: String
    let wide: Bool
    @Binding var hover: Double?
    let accessibilityValue: String
    @ViewBuilder var summary: Summary
    @ViewBuilder var chart: Plot

    var body: some View {
        let layout = StatsBoardLayout.self
        Group {
            if wide {
                HStack(alignment: .center, spacing: layout.summaryGap) {
                    VStack(alignment: .leading, spacing: 8) {
                        titleRow
                        summary
                    }
                    .frame(width: layout.summaryWidth, alignment: .leading)
                    plot.frame(height: 76)
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    titleRow
                    summary
                    plot.frame(height: 50)
                        .padding(.top, 2)
                }
            }
        }
        .padding(layout.padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.background.secondary))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.separator.opacity(0.6), lineWidth: 0.5))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(accessibilityValue)
    }

    private var titleRow: some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: symbol)
        }
        .font(.subheadline.weight(.medium))
        .foregroundStyle(.secondary)
    }

    private var plot: some View {
        chart
            .frame(maxWidth: .infinity)
            .overlay { ScrubRule(hover: $hover) }
    }
}

/// Shared so the time axis lines up with the charts' column.
private enum StatsBoardLayout {
    static let padding: CGFloat = 14
    static let summaryWidth: CGFloat = 172
    static let summaryGap: CGFloat = 18
}

/// A vertical rule at the shared hover position; tracks the pointer.
private struct ScrubRule: View {
    @Binding var hover: Double?

    var body: some View {
        GeometryReader { proxy in
            Color.clear
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let point):
                        hover = min(1, max(0, point.x / max(1, proxy.size.width)))
                    case .ended:
                        hover = nil
                    }
                }
                .overlay(alignment: .leading) {
                    if let hover {
                        Rectangle()
                            .fill(.primary.opacity(0.28))
                            .frame(width: 1)
                            .offset(x: hover * proxy.size.width - 0.5)
                            .allowsHitTesting(false)
                    }
                }
        }
    }
}

private struct Headline: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.title2.weight(.semibold))
            .monospacedDigit()
            .lineLimit(1)
            .contentTransition(.numericText())
    }
}

private struct Caption: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .monospacedDigit()
            .lineLimit(1)
    }
}

/// Legend and number in one: a swatch matching the chart's line, the
/// direction, and the current rate.
private struct SeriesValue: View {
    let color: Color
    let label: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Capsule()
                .fill(color)
                .frame(width: 10, height: 3)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 44, alignment: .leading)
            Text(value)
                .font(.title3.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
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
            do {
                detail = try await store.inspect(container.id)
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
                    let streak = detail.State?.Health?.FailingStreak ?? 0
                    LabeledContent("Health") {
                        HStack(spacing: 5) {
                            Image(systemName: Self.healthSymbol(health))
                                .foregroundStyle(Self.healthColor(health))
                                .imageScale(.small)
                            Text(verbatim: health.capitalized + (streak > 0 ? " · \(streak) failing" : ""))
                                .font(.callout)
                        }
                    }
                }
            }

            if !container.ports.isEmpty {
                Section("Ports") {
                    ForEach(container.publishedPorts, id: \.self) { port in
                        LabeledContent {
                            PortChip(port: port)
                        } label: {
                            Text(verbatim: "\(port.privatePort)/\(port.type)")
                                .font(.callout.monospaced())
                        }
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
                            HStack(spacing: 6) {
                                Image(systemName: Self.mountSymbol(mount.type))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 16)
                                    .help(Self.mountKind(mount.type))
                                Text(mount.destination).font(.callout.monospaced())
                                if !mount.readWrite {
                                    Label("read-only", systemImage: "lock.fill")
                                        .labelStyle(.iconOnly)
                                        .imageScale(.small)
                                        .foregroundStyle(.secondary)
                                        .help("Read-only")
                                }
                            }
                        }
                        .accessibilityElement(children: .combine)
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

    private static func mountSymbol(_ type: String) -> String {
        switch type {
        case "volume": "cylinder.split.1x2"
        case "bind": "folder"
        case "tmpfs": "memorychip"
        default: "externaldrive"
        }
    }

    private static func mountKind(_ type: String) -> String {
        switch type {
        case "volume": "Volume"
        case "bind": "Bind mount"
        case "tmpfs": "tmpfs (in memory)"
        default: type
        }
    }

    private static func healthSymbol(_ status: String) -> String {
        switch status {
        case "healthy": "checkmark.circle.fill"
        case "unhealthy": "exclamationmark.triangle.fill"
        default: "circle.dashed"
        }
    }

    private static func healthColor(_ status: String) -> Color {
        switch status {
        case "healthy": Theme.running
        case "unhealthy": Theme.warning
        default: Theme.idle
        }
    }

    private func isSecret(_ key: String) -> Bool {
        let upper = key.uppercased()
        return ["SECRET", "PASSWORD", "PASSWD", "TOKEN", "KEY", "CREDENTIAL", "PRIVATE", "AUTH"].contains { upper.contains($0) }
    }
}
