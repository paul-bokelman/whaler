import SwiftUI
import WhalerCore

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
        Table(rows, selection: $model.imageSelection, sortOrder: $sortOrder) {
            TableColumn("Repository", value: \.repository) { row in
                HStack(spacing: 7) {
                    Image(systemName: row.inUse > 0 ? "square.stack.3d.up.fill" : "square.stack.3d.up")
                        .foregroundStyle(row.inUse > 0 ? Theme.sky : .secondary)
                    Text(row.repository)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(row.image.isDangling ? .secondary : .primary)
                }
            }
            .width(min: 160, ideal: 240)
            TableColumn("Tag", value: \.tag) { row in
                Text(row.tag).foregroundStyle(.secondary).lineLimit(1)
            }
            .width(min: 50, ideal: 90)
            TableColumn("Size", value: \.size) { row in
                Text(Format.bytes(row.size)).monospacedDigit()
            }
            .width(min: 60, ideal: 80)
            TableColumn("Created", value: \.created) { row in
                Text(row.created, format: .relative(presentation: .named))
                    .foregroundStyle(.secondary)
            }
            .width(min: 80, ideal: 110)
            TableColumn("Used", value: \.inUse) { row in
                Text(row.inUse > 0 ? "\(row.inUse)" : "—")
                    .monospacedDigit()
                    .foregroundStyle(row.inUse > 0 ? .primary : .tertiary)
            }
            .width(40)
        }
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
                    HStack(spacing: 12) {
                        Image(systemName: "square.stack.3d.up.fill")
                            .font(.title)
                            .foregroundStyle(Theme.brandGradient)
                        VStack(alignment: .leading) {
                            Text(image.repository).font(.title3.weight(.semibold)).textSelection(.enabled)
                            Text(image.tag).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }
                Section("Details") {
                    LabeledContent("ID") { Text(image.shortID).font(.callout.monospaced()).textSelection(.enabled) }
                    LabeledContent("Size") { Text(Format.bytes(image.size)).monospacedDigit() }
                    LabeledContent("Created") { Text(image.created, format: .dateTime.year().month().day().hour().minute()) }
                    if image.repoTags.count > 1 {
                        LabeledContent("Tags") {
                            Text(image.repoTags.joined(separator: "\n")).multilineTextAlignment(.trailing).textSelection(.enabled)
                        }
                    }
                }
                Section("Used by") {
                    if usedBy.isEmpty {
                        Text("No containers").foregroundStyle(.secondary)
                    } else {
                        ForEach(usedBy) { container in
                            Button {
                                model.sidebar = .containers
                                model.show(container: container.id)
                            } label: {
                                HStack {
                                    StatusIndicator(container: container)
                                    Text(container.name)
                                    Spacer()
                                    Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                Section {
                    Button("Delete Image…", role: .destructive) { confirmDelete = true }
                        .disabled(!usedBy.isEmpty || deleting)
                        .help(usedBy.isEmpty ? "" : "Remove the containers using this image first")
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
        Table(rows, selection: $model.volumeSelection, sortOrder: $sortOrder) {
            TableColumn("Name", value: \.name) { row in
                HStack(spacing: 7) {
                    Image(systemName: row.inUse > 0 ? "externaldrive.fill" : "externaldrive")
                        .foregroundStyle(row.inUse > 0 ? Theme.sky : .secondary)
                    Text(row.name)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(row.volume.isAnonymous ? .secondary : .primary)
                }
            }
            .width(min: 160, ideal: 260)
            TableColumn("Project", value: \.project) { row in
                Text(row.project).foregroundStyle(.secondary).lineLimit(1)
            }
            .width(min: 60, ideal: 130)
            TableColumn("Size", value: \.size) { row in
                Text(row.size >= 0 ? Format.bytes(row.size) : "…")
                    .monospacedDigit()
                    .foregroundStyle(row.size >= 0 ? .primary : .tertiary)
            }
            .width(min: 60, ideal: 80)
            TableColumn("Used", value: \.inUse) { row in
                Text(row.inUse > 0 ? "\(row.inUse)" : "—")
                    .monospacedDigit()
                    .foregroundStyle(row.inUse > 0 ? .primary : .tertiary)
            }
            .width(40)
        }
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
                    HStack(spacing: 12) {
                        Image(systemName: "externaldrive.fill")
                            .font(.title)
                            .foregroundStyle(Theme.brandGradient)
                        VStack(alignment: .leading) {
                            Text(volume.isAnonymous ? "Anonymous volume" : volume.name)
                                .font(.title3.weight(.semibold))
                                .textSelection(.enabled)
                            if let project = volume.project { Text(project).foregroundStyle(.secondary) }
                        }
                    }
                    .padding(.vertical, 4)
                }
                Section("Details") {
                    if volume.isAnonymous {
                        LabeledContent("Name") { Text(volume.name).font(.caption.monospaced()).textSelection(.enabled) }
                    }
                    LabeledContent("Driver", value: volume.driver)
                    if let size = store.volumeUsage[volume.name]?.Size, size >= 0 {
                        LabeledContent("Size") { Text(Format.bytes(size)).monospacedDigit() }
                    }
                    if let created = volume.createdAt {
                        LabeledContent("Created") { Text(created, format: .dateTime.year().month().day().hour().minute()) }
                    }
                    LabeledContent("Mountpoint (in VM)") {
                        Text(volume.mountpoint).font(.caption.monospaced()).textSelection(.enabled).lineLimit(2).truncationMode(.middle)
                    }
                }
                Section("Used by") {
                    if usedBy.isEmpty {
                        Text("No containers").foregroundStyle(.secondary)
                    } else {
                        ForEach(usedBy) { container in
                            Button {
                                model.sidebar = .containers
                                model.show(container: container.id)
                            } label: {
                                HStack {
                                    StatusIndicator(container: container)
                                    Text(container.name)
                                    Spacer()
                                    Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                Section {
                    Button("Delete Volume…", role: .destructive) { confirmDelete = true }
                        .disabled(!usedBy.isEmpty || deleting)
                        .help(usedBy.isEmpty ? "" : "Remove the containers using this volume first")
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

// MARK: - Clean up

struct CleanupView: View {
    @Environment(DockerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var usage: DiskUsage?
    @State private var running: DockerClient.PruneTarget?
    @State private var confirm: DockerClient.PruneTarget?
    @State private var reclaimedTotal: Int64 = 0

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
                VStack(spacing: 10) {
                    row(.buildCache, "Build cache", "hammer", usage.buildCache, "Layers cached by docker build. Rebuilt on demand.")
                    row(.unusedImages, "Unused images", "square.stack.3d.up", usage.images, "Images no container uses. Pull or build again when needed.")
                    row(.stoppedContainers, "Stopped containers", "shippingbox", usage.containers, "Their writable layers. Named volumes are kept.")
                    row(.anonymousVolumes, "Anonymous volumes", "externaldrive", usage.volumes, "Unnamed volumes no container uses. Named volumes (databases) are never touched.")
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

    private func row(_ target: DockerClient.PruneTarget, _ title: String, _ symbol: String, _ category: DiskUsage.Category, _ help: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(Theme.sky)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title).font(.headline)
                    Text("\(Format.bytes(category.total)) total").foregroundStyle(.secondary).monospacedDigit()
                }
                Text(help).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if category.total > 0 {
                    ProgressView(value: Double(category.reclaimable), total: Double(max(category.total, category.reclaimable)))
                        .tint(Theme.sky)
                        .controlSize(.small)
                }
            }
            Spacer(minLength: 12)
            VStack(alignment: .trailing, spacing: 4) {
                Text(Format.bytes(category.reclaimable))
                    .font(.headline)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                if running == target {
                    ProgressView().controlSize(.small)
                } else {
                    Button("Reclaim") { confirm = target }
                        .controlSize(.small)
                        .disabled(category.reclaimable == 0 || running != nil)
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.background.secondary))
    }

    private func load() async {
        guard let client = store.client else { return }
        usage = try? await client.diskUsage()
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
