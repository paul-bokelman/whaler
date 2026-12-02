import SwiftUI
import WhalerCore

// Images and volumes share one visual language: a glyph that is filled when
// something uses the item and hollow when nothing does, a linear size bar
// against the largest item, and an in-use dot. Images draw in `Theme.cpu` and
// volumes in `Theme.netOut`, the same colours as their Clean Up segments.

// MARK: - Images

struct ImageRow: Identifiable, Hashable {
    let image: ImageSummary
    let usedBy: [ContainerSummary]

    var id: String { image.id }
    var repository: String { image.repository }
    var tag: String { image.tag }
    var size: Int64 { image.size }
    var created: Date { image.created }
    var inUse: Int { usedBy.count }
}

struct ImagesView: View {
    @Environment(DockerStore.self) private var store
    @Bindable private var model = WindowModel.shared
    @State private var sortOrder = [KeyPathComparator(\ImageRow.created, order: .reverse)]

    var body: some View {
        let rows = self.rows
        let largest = store.images.map(\.size).max() ?? 0
        Table(rows, selection: $model.imageSelection, sortOrder: $sortOrder) {
            TableColumn("Image", value: \.repository) { row in
                HStack(spacing: 7) {
                    ResourceGlyph(symbol: "square.stack.3d.up", inUse: row.inUse > 0, dimmed: row.image.isDangling)
                    Text(row.repository)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(row.image.isDangling ? .secondary : .primary)
                        .layoutPriority(1)
                    if !row.image.isDangling {
                        TagCapsule(text: row.tag)
                    }
                }
                .help(row.image.repoTags.first ?? "Untagged image \(row.image.shortID)")
            }
            .width(min: 150, ideal: 230)
            TableColumn("Size", value: \.size) { row in
                SizeCell(size: row.size, largest: largest, tint: Theme.cpu, dimmed: row.image.isDangling)
            }
            .width(SizeCell.width)
            TableColumn("Age", value: \.created) { row in
                Text(RelativeAge.text(row.created, suffix: false))
                    .monospacedDigit()
                    .foregroundStyle(row.image.isDangling ? .tertiary : .secondary)
                    .help(row.created.formatted(date: .abbreviated, time: .shortened))
            }
            .width(34)
            TableColumn("In use", value: \.inUse) { row in
                UsageDot(count: row.inUse)
            }
            .width(46)
        }
        .alternatingRowBackgrounds(.disabled)
        .contextMenu(forSelectionType: String.self) { ids in
            if ids.count == 1, let row = rows.first(where: { $0.id == ids.first }) {
                Button("Copy Reference", systemImage: "doc.on.doc") {
                    store.copy(row.image.repoTags.first ?? row.image.shortID, label: "image reference")
                }
                Button("Copy ID", systemImage: "number") { store.copy(row.image.id, label: "image ID") }
            }
        }
        .overlay {
            if rows.isEmpty {
                if !model.search.isEmpty {
                    ContentUnavailableView.search(text: model.search)
                } else if store.hasLoadedImages {
                    WhaleEmptyState(title: "No images", message: "Pulled and built images show up here.")
                }
            }
        }
    }

    private var rows: [ImageRow] {
        let byImage = Dictionary(grouping: store.containers, by: \.imageID)
        let query = model.search.lowercased()
        return store.images
            .map { ImageRow(image: $0, usedBy: byImage[$0.id] ?? []) }
            .filter { query.isEmpty || $0.image.repoTags.joined(separator: " ").lowercased().contains(query) || $0.image.shortID.contains(query) }
            .sorted(using: sortOrder)
    }
}

struct ImageDetailView: View {
    @Environment(DockerStore.self) private var store
    @Bindable private var model = WindowModel.shared
    @State private var confirmDelete = false
    @State private var deleting = false

    var body: some View {
        if model.imageSelection.count == 1, let image = store.images.first(where: { $0.id == model.imageSelection.first }) {
            let usedBy = store.containers.filter { $0.imageID == image.id }
            Form {
                Section {
                    DetailHeader(symbol: "square.stack.3d.up.fill",
                                 title: image.isDangling ? "Untagged image" : image.repository,
                                 tag: image.isDangling ? nil : image.tag,
                                 subtitle: nil)
                    ShareOfTotal(size: image.size,
                                 total: store.images.reduce(0) { $0 + $1.size },
                                 count: store.images.count,
                                 noun: "images",
                                 tint: Theme.cpu)
                }
                Section("Details") {
                    LabeledContent("ID") { Text(image.shortID).font(.callout.monospaced()).textSelection(.enabled) }
                    LabeledContent("Created") {
                        Text("\(image.created.formatted(date: .abbreviated, time: .shortened)) · \(RelativeAge.text(image.created))")
                    }
                    if image.repoTags.count > 1 {
                        LabeledContent("Tags") {
                            Text(image.repoTags.joined(separator: "\n")).multilineTextAlignment(.trailing).textSelection(.enabled)
                        }
                    }
                }
                UsedBySection(containers: usedBy, model: model)
                Section {
                    DeleteRow(title: "Delete Image…",
                              blockers: usedBy.count,
                              freeNote: "You can pull or build it again later.",
                              busy: deleting) { confirmDelete = true }
                }
            }
            .formStyle(.grouped)
            .confirmationDialog("Delete \(image.repoTags.first ?? image.shortID)?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete Image", role: .destructive) {
                    deleting = true
                    Task {
                        if await store.removeImage(image.id) { model.imageSelection = [] }
                        deleting = false
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("You can pull or build it again later.")
            }
        } else {
            WhaleEmptyState(title: "Pick an image", message: "\(store.images.count) images · \(Format.bytes(store.images.reduce(0) { $0 + $1.size }))")
        }
    }
}

// MARK: - Volumes

struct VolumeRow: Identifiable, Hashable {
    let volume: Volume
    let usedBy: [ContainerSummary]
    let size: Int64

    var id: String { volume.name }
    var name: String { volume.isAnonymous ? "Anonymous · \(volume.name.prefix(10))" : volume.name }
    var project: String { volume.project ?? "" }
    var inUse: Int { usedBy.count }
    var created: Date { volume.createdAt ?? .distantPast }
}

struct VolumesView: View {
    @Environment(DockerStore.self) private var store
    @Bindable private var model = WindowModel.shared
    @State private var sortOrder = [KeyPathComparator(\VolumeRow.name)]

    var body: some View {
        let rows = self.rows
        let largest = rows.map(\.size).max() ?? 0
        Table(rows, selection: $model.volumeSelection, sortOrder: $sortOrder) {
            TableColumn("Name", value: \.name) { row in
                let dimmed = row.volume.isAnonymous || row.inUse == 0
                HStack(spacing: 7) {
                    ResourceGlyph(symbol: "externaldrive", inUse: row.inUse > 0, dimmed: row.volume.isAnonymous)
                    Text(row.name)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(dimmed ? .secondary : .primary)
                        .layoutPriority(1)
                    if !row.project.isEmpty {
                        Text(row.project)
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
                .help(row.project.isEmpty ? row.volume.name : "\(row.volume.name) · compose project \(row.project)")
            }
            .width(min: 150, ideal: 230)
            TableColumn("Size", value: \.size) { row in
                SizeCell(size: row.size, largest: largest, tint: Theme.netOut, dimmed: row.inUse == 0)
            }
            .width(SizeCell.width)
            TableColumn("In use", value: \.inUse) { row in
                UsageDot(count: row.inUse)
            }
            .width(46)
        }
        .alternatingRowBackgrounds(.disabled)
        .contextMenu(forSelectionType: String.self) { ids in
            if ids.count == 1, let name = ids.first {
                Button("Copy Name", systemImage: "doc.on.doc") { store.copy(name, label: "volume name") }
            }
        }
        .overlay {
            if rows.isEmpty {
                if !model.search.isEmpty {
                    ContentUnavailableView.search(text: model.search)
                } else if store.hasLoadedVolumes {
                    WhaleEmptyState(title: "No volumes", message: "Named and anonymous volumes show up here.")
                }
            }
        }
        .task { await store.loadVolumeUsage() }
    }

    private var rows: [VolumeRow] {
        var usage: [String: [ContainerSummary]] = [:]
        for container in store.containers {
            for mount in container.mounts where mount.type == "volume" {
                if let name = mount.name { usage[name, default: []].append(container) }
            }
        }
        let query = model.search.lowercased()
        return store.volumes
            .map { VolumeRow(volume: $0, usedBy: usage[$0.name] ?? [], size: store.volumeUsage[$0.name]?.Size ?? -1) }
            .filter { query.isEmpty || $0.volume.name.lowercased().contains(query) || $0.project.lowercased().contains(query) }
            .sorted(using: sortOrder)
    }
}

struct VolumeDetailView: View {
    @Environment(DockerStore.self) private var store
    @Bindable private var model = WindowModel.shared
    @State private var confirmDelete = false
    @State private var deleting = false

    var body: some View {
        if model.volumeSelection.count == 1, let volume = store.volumes.first(where: { $0.name == model.volumeSelection.first }) {
            let usedBy = store.containers.filter { $0.mounts.contains { $0.name == volume.name } }
            Form {
                Section {
                    DetailHeader(symbol: "externaldrive.fill",
                                 title: volume.isAnonymous ? "Anonymous volume" : volume.name,
                                 tag: nil,
                                 subtitle: volume.project.map { "Compose project \($0)" })
                    if let size = store.volumeUsage[volume.name]?.Size, size >= 0 {
                        ShareOfTotal(size: size,
                                     total: store.volumeUsage.values.reduce(0) { $0 + max(0, $1.Size) },
                                     count: store.volumes.count,
                                     noun: "volumes",
                                     tint: Theme.netOut)
                    }
                }
                Section("Details") {
                    if volume.isAnonymous {
                        LabeledContent("Name") { Text(volume.name).font(.caption.monospaced()).textSelection(.enabled) }
                    }
                    LabeledContent("Driver", value: volume.driver)
                    if let created = volume.createdAt {
                        LabeledContent("Created") {
                            Text("\(created.formatted(date: .abbreviated, time: .shortened)) · \(RelativeAge.text(created))")
                        }
                    }
                    LabeledContent("Mountpoint (in VM)") {
                        Text(volume.mountpoint).font(.caption.monospaced()).textSelection(.enabled).lineLimit(2).truncationMode(.middle)
                    }
                }
                UsedBySection(containers: usedBy, model: model)
                Section {
                    DeleteRow(title: "Delete Volume…",
                              blockers: usedBy.count,
                              freeNote: "Erases everything stored in it.",
                              busy: deleting) { confirmDelete = true }
                }
            }
            .formStyle(.grouped)
            .confirmationDialog("Delete volume “\(volume.isAnonymous ? String(volume.name.prefix(12)) : volume.name)”?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete Volume", role: .destructive) {
                    deleting = true
                    Task {
                        if await store.removeVolume(volume.name) { model.volumeSelection = [] }
                        deleting = false
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Everything stored in it is permanently erased. This can't be undone.")
            }
        } else {
            WhaleEmptyState(title: "Pick a volume", message: "\(store.volumes.count) volumes")
        }
    }
}

// MARK: - Shared pieces (private to images and volumes)

/// Filled glyph when a container uses the item, hollow when nothing does,
/// faint when it's dangling or anonymous.
private struct ResourceGlyph: View {
    let symbol: String
    let inUse: Bool
    var dimmed = false
    @Environment(\.backgroundProminence) private var prominence

    var body: some View {
        Image(systemName: inUse ? "\(symbol).fill" : symbol)
            .foregroundStyle(inUse && prominence != .increased ? AnyShapeStyle(Theme.sky)
                             : dimmed ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.secondary))
            .frame(width: 18)
            .accessibilityLabel(inUse ? "In use" : "Unused")
    }
}

/// A tag that never truncates: the repository gives way first.
private struct TagCapsule: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(Capsule().fill(.quaternary.opacity(0.7)))
            .fixedSize()
    }
}

/// Linear bar against the largest item, then the number in a fixed slot.
private struct SizeCell: View {
    static let barWidth: CGFloat = 36
    static let numberWidth: CGFloat = 60
    static let width: CGFloat = barWidth + 8 + numberWidth

    let size: Int64
    let largest: Int64
    let tint: Color
    var dimmed = false
    /// Selected rows sit on the accent colour, so the bar turns white there.
    @Environment(\.backgroundProminence) private var prominence

    var body: some View {
        let known = size >= 0
        let selected = prominence == .increased
        HStack(spacing: 8) {
            MicroBar(fraction: known && largest > 0 ? Double(size) / Double(largest) : nil,
                     tint: (selected ? Color.white : tint).opacity(dimmed ? 0.5 : 1))
                .frame(width: Self.barWidth)
            LiveValue(text: known ? Format.bytes(size) : "…", width: Self.numberWidth,
                      style: known && !dimmed ? .primary : .secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Size")
        .accessibilityValue(known ? Format.bytes(size) : "Measuring")
    }
}

/// Filled dot and count when containers use the item, hollow when none do.
private struct UsageDot: View {
    let count: Int

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: count > 0 ? "circle.fill" : "circle")
                .font(.system(size: 7, weight: .semibold))
                .foregroundStyle(count > 0 ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tertiary))
            if count > 0 {
                Text("\(count)").monospacedDigit()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("In use")
        .accessibilityValue(count > 0 ? "\(count) container\(count == 1 ? "" : "s")" : "Not in use")
        .help(count > 0 ? "Used by \(count) container\(count == 1 ? "" : "s")" : "No container uses this")
    }
}

/// Compact relative age, matching container ages ("5d ago", "3mo ago");
/// without the suffix under an "Age" header.
private enum RelativeAge {
    static func text(_ date: Date, now: Date = .now, suffix: Bool = true) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        let day = 86_400.0
        let span: String
        switch seconds {
        case ..<60: return "now"
        case ..<3_600: span = "\(Int(seconds / 60))m"
        case ..<day: span = "\(Int(seconds / 3_600))h"
        case ..<(day * 14): span = "\(Int(seconds / day))d"
        case ..<(day * 60): span = "\(Int(seconds / (day * 7)))w"
        case ..<(day * 365): span = "\(Int(seconds / (day * 30)))mo"
        default: span = "\(Int(seconds / (day * 365)))y"
        }
        return suffix ? "\(span) ago" : span
    }
}

private struct DetailHeader: View {
    let symbol: String
    let title: String
    let tag: String?
    let subtitle: String?

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.title)
                .foregroundStyle(Theme.brandGradient)
                .frame(width: 34)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(title)
                        .font(.title3.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                    if let tag { TagCapsule(text: tag) }
                }
                if let subtitle {
                    Text(subtitle).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 4)
    }
}

/// This item's size as a share of all items of its kind.
private struct ShareOfTotal: View {
    let size: Int64
    let total: Int64
    let count: Int
    let noun: String
    let tint: Color

    var body: some View {
        let fraction = total > 0 ? min(1, Double(size) / Double(total)) : 0
        let share = "\(Format.percent(fraction * 100)) of all \(noun)"
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline) {
                Text(Format.bytes(size))
                    .font(.title3.weight(.semibold))
                    .monospacedDigit()
                Text(share)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Spacer(minLength: 8)
                Text("\(Format.bytes(total)) in \(count) \(noun)")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
                    .lineLimit(1)
            }
            MicroBar(fraction: fraction, tint: tint, height: 6)
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Size")
        .accessibilityValue("\(Format.bytes(size)), \(share)")
    }
}

private struct UsedBySection: View {
    let containers: [ContainerSummary]
    let model: WindowModel

    var body: some View {
        Section("Used by") {
            if containers.isEmpty {
                Label("No containers", systemImage: "circle")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(containers) { container in
                    Button {
                        model.sidebar = .containers
                        model.show(container: container.id)
                    } label: {
                        HStack {
                            StatusIndicator(container: container)
                            Text(container.name)
                            Text(container.stateSentence)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

/// A destructive action that says why it's unavailable instead of just
/// greying out.
private struct DeleteRow: View {
    let title: String
    let blockers: Int
    let freeNote: String
    let busy: Bool
    let action: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: blockers > 0 ? "lock.fill" : "trash")
                .foregroundStyle(blockers > 0 ? AnyShapeStyle(.tertiary) : AnyShapeStyle(Theme.failure))
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(blockers > 0 ? "In use by \(blockers) container\(blockers == 1 ? "" : "s")" : "Not used by any container")
                Text(blockers > 0 ? "Remove \(blockers == 1 ? "it" : "them") first to delete." : freeNote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            if busy {
                ProgressView().controlSize(.small)
            } else {
                Button(role: .destructive, action: action) {
                    Text(title).foregroundStyle(blockers > 0 ? AnyShapeStyle(.tertiary) : AnyShapeStyle(Theme.failure))
                }
                .disabled(blockers > 0)
                .help(blockers > 0 ? "Remove the containers using it first" : "")
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Clean up

struct CleanupView: View {
    @Environment(DockerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var usage: DiskUsage?
    @State private var running: DockerClient.PruneTarget?
    @State private var confirm: DockerClient.PruneTarget?
    @State private var reclaimedTotal: Int64 = 0

    /// One kind of disk use. Order and colours follow the validated
    /// adjacent order: memory, cpu, netIn, netOut.
    private struct Kind: Identifiable {
        let target: DockerClient.PruneTarget
        let title: String
        let symbol: String
        let color: Color
        let category: DiskUsage.Category
        let help: String

        var id: String { title }
        var share: Double { category.total > 0 ? min(1, Double(category.reclaimable) / Double(category.total)) : 0 }
    }

    private func kinds(_ usage: DiskUsage) -> [Kind] {
        [
            Kind(target: .buildCache, title: "Build cache", symbol: "hammer.fill", color: Theme.memory,
                 category: usage.buildCache, help: "Layers cached by docker build. Rebuilt on demand."),
            Kind(target: .unusedImages, title: "Unused images", symbol: "square.stack.3d.up.fill", color: Theme.cpu,
                 category: usage.images, help: "Images no container uses. Pull or build again when needed."),
            Kind(target: .stoppedContainers, title: "Stopped containers", symbol: "shippingbox.fill", color: Theme.netIn,
                 category: usage.containers, help: "Their writable layers. Named volumes are kept."),
            Kind(target: .anonymousVolumes, title: "Anonymous volumes", symbol: "externaldrive.fill", color: Theme.netOut,
                 category: usage.volumes, help: "Unnamed volumes no container uses. Named volumes (databases) are never touched."),
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(systemName: "sparkles")
                    .font(.title)
                    .foregroundStyle(Theme.brandGradient)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Clean Up").font(.title2.weight(.semibold))
                    Text(reclaimedTotal > 0 ? "Reclaimed \(Format.bytes(reclaimedTotal)) so far" : "See what's using disk and reclaim what isn't needed.")
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                }
            }

            if let usage {
                let kinds = kinds(usage)
                overview(kinds)
                VStack(spacing: 8) {
                    ForEach(kinds) { row($0) }
                }
            } else {
                HStack {
                    Spacer()
                    ProgressView("Measuring disk usage…")
                    Spacer()
                }
                .frame(height: 200)
            }

            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 540)
        .task { await load() }
        .confirmationDialog(confirmTitle, isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }), titleVisibility: .visible) {
            Button("Clean Up", role: .destructive) {
                if let target = confirm { prune(target) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This can't be undone.")
        }
    }

    private var confirmTitle: String {
        switch confirm {
        case .buildCache: "Remove all unused build cache?"
        case .unusedImages: "Remove every image no container uses?"
        case .stoppedContainers: "Remove all stopped containers?"
        case .anonymousVolumes: "Remove unused anonymous volumes?"
        case nil: ""
        }
    }

    /// Headline plus one bar for all of Docker's disk use. Each segment is a
    /// category's total; its solid part is what Clean Up can give back.
    private func overview(_ kinds: [Kind]) -> some View {
        let total = kinds.reduce(Int64(0)) { $0 + $1.category.total }
        let reclaimable = kinds.reduce(Int64(0)) { $0 + $1.category.reclaimable }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(Format.bytes(reclaimable))
                    .font(.title.weight(.semibold))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                Text("reclaimable of \(Format.bytes(total)) used")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Spacer()
            }
            StackedBar(segments: kinds.map {
                StackedBar.Segment(id: $0.id, value: Double($0.category.total), color: $0.color, emphasis: $0.share)
            }, height: 14)
            HStack(spacing: 14) {
                ShadeKey(solid: true, text: "Reclaimable")
                ShadeKey(solid: false, text: "In use or kept")
                Spacer()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Disk use")
        .accessibilityValue("\(Format.bytes(reclaimable)) reclaimable of \(Format.bytes(total)). "
            + kinds.map { "\($0.title) \(Format.bytes($0.category.reclaimable)) of \(Format.bytes($0.category.total))" }.joined(separator: ", "))
    }

    private func row(_ kind: Kind) -> some View {
        let category = kind.category
        return HStack(alignment: .center, spacing: 12) {
            Image(systemName: kind.symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(kind.color)
                .frame(width: 28, height: 28)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(kind.color.opacity(0.16)))
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(kind.title).font(.headline)
                    Spacer(minLength: 8)
                    Text(Format.bytes(category.reclaimable))
                        .font(.headline)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    Text("of \(Format.bytes(category.total))")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                StackedBar(segments: [
                    StackedBar.Segment(id: kind.id, value: Double(max(category.total, 1)), color: kind.color, emphasis: kind.share),
                ], height: 5)
                Text(kind.help)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Group {
                if running == kind.target {
                    ProgressView().controlSize(.small)
                } else {
                    Button("Reclaim") { confirm = kind.target }
                        .controlSize(.small)
                        .disabled(category.reclaimable == 0 || running != nil)
                }
            }
            .frame(width: 64)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.background.secondary))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.separator.opacity(0.6), lineWidth: 0.5))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(kind.title)
        .accessibilityValue("\(Format.bytes(category.reclaimable)) reclaimable of \(Format.bytes(category.total))")
    }

    private func load() async {
        usage = await store.diskUsage()
    }

    private func prune(_ target: DockerClient.PruneTarget) {
        running = target
        Task {
            if let reclaimed = await store.prune(target) {
                withAnimation { reclaimedTotal += reclaimed }
                store.show("Reclaimed \(Format.bytes(reclaimed))", isError: false)
            }
            await load()
            running = nil
        }
    }
}

/// Legend for the solid and light halves of the Clean Up bars.
private struct ShadeKey: View {
    let solid: Bool
    let text: String

    var body: some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(solid ? AnyShapeStyle(.secondary) : AnyShapeStyle(.secondary.opacity(0.32)))
                .frame(width: 12, height: 8)
            Text(text).foregroundStyle(.secondary)
        }
        .font(.caption)
    }
}
