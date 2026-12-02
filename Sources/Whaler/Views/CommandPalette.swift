import SwiftUI
import WhalerCore

/// ⌘K: jump to any container or run an action by typing a few letters.
struct CommandPalette: View {
    @Environment(DockerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var highlighted = 0
    @FocusState private var focused: Bool

    struct Command: Identifiable {
        let id: String
        let title: String
        let subtitle: String
        let symbol: String
        let tint: Color
        let keywords: String
        /// Container rows show the shared status glyph instead of `symbol`.
        var container: ContainerSummary? = nil
        let run: @MainActor () -> Void
    }

    var body: some View {
        let results = ranked
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                TextField("Jump to a container or run a command…", text: $query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($focused)
                    .onSubmit { run(results) }
                    .onKeyPress(.downArrow) { move(1, in: results); return .handled }
                    .onKeyPress(.upArrow) { move(-1, in: results); return .handled }
            }
            .padding(14)

            Divider()

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(Array(results.enumerated()), id: \.element.id) { index, command in
                            row(command, isHighlighted: index == highlighted)
                                .id(index)
                                .onTapGesture {
                                    highlighted = index
                                    run(results)
                                }
                        }
                    }
                    .padding(6)
                }
                .onChange(of: highlighted) { proxy.scrollTo(highlighted) }
            }
            .frame(height: 340)
            .overlay {
                if results.isEmpty {
                    Text("No matches").foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: 560)
        .onAppear { focused = true }
        .onChange(of: query) { highlighted = 0 }
        .onKeyPress(.escape) { dismiss(); return .handled }
    }

    private func row(_ command: Command, isHighlighted: Bool) -> some View {
        HStack(spacing: 10) {
            Group {
                if let container = command.container {
                    StatusIndicator(container: container, size: 12)
                } else {
                    Image(systemName: command.symbol).foregroundStyle(command.tint)
                }
            }
            .frame(width: 20)
            Text(command.title).lineLimit(1)
            Text(command.subtitle)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer()
            if isHighlighted {
                Image(systemName: "return").foregroundStyle(.secondary).font(.caption)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(isHighlighted ? Theme.sky.opacity(0.18) : .clear))
        .contentShape(Rectangle())
    }

    private func move(_ delta: Int, in results: [Command]) {
        guard !results.isEmpty else { return }
        highlighted = (highlighted + delta + results.count) % results.count
    }

    private func run(_ results: [Command]) {
        guard results.indices.contains(highlighted) else { return }
        let command = results[highlighted]
        dismiss()
        command.run()
    }

    // MARK: Commands

    private var commands: [Command] {
        let model = WindowModel.shared
        var list: [Command] = []

        for container in store.containers {
            let place = container.project.map { "\($0) · " } ?? ""
            list.append(Command(id: "open-\(container.id)", title: container.displayName, subtitle: place + container.statusLabel,
                                symbol: container.statusSymbol, tint: container.statusColor,
                                keywords: "\(container.name) \(container.image)", container: container) {
                model.show(container: container.id)
            })
            let actions: [ContainerAction] = container.state.isActive ? [.restart, .stop] : [.start]
            for action in actions {
                list.append(Command(id: "\(action.rawValue)-\(container.id)", title: "\(action.title) \(container.displayName)",
                                    subtitle: container.project ?? "", symbol: action.symbol, tint: .secondary,
                                    keywords: container.name) {
                    store.perform(action, on: [container.id])
                })
            }
            list.append(Command(id: "logs-\(container.id)", title: "Logs: \(container.displayName)", subtitle: container.project ?? "",
                                symbol: "text.alignleft", tint: .secondary, keywords: container.name) {
                model.show(container: container.id, tab: .logs)
            })
        }

        for group in store.groups where group.project != nil {
            if group.runningCount < group.containers.count {
                list.append(Command(id: "startgroup-\(group.id)", title: "Start \(group.title)", subtitle: "compose project",
                                    symbol: "play.fill", tint: .secondary, keywords: "up compose") {
                    store.perform(.start, onGroup: group)
                })
            }
            if group.runningCount > 0 {
                list.append(Command(id: "stopgroup-\(group.id)", title: "Stop \(group.title)", subtitle: "compose project",
                                    symbol: "stop.fill", tint: .secondary, keywords: "down compose") {
                    store.perform(.stop, onGroup: group)
                })
            }
        }

        list += [
            Command(id: "go-containers", title: "Containers", subtitle: "Go", symbol: "shippingbox", tint: Theme.sky, keywords: "show") { model.sidebar = .containers },
            Command(id: "go-images", title: "Images", subtitle: "Go", symbol: "square.stack.3d.up", tint: Theme.sky, keywords: "show") { model.sidebar = .images },
            Command(id: "go-volumes", title: "Volumes", subtitle: "Go", symbol: "externaldrive", tint: Theme.sky, keywords: "show") { model.sidebar = .volumes },
            Command(id: "cleanup", title: "Clean Up…", subtitle: "Reclaim disk space", symbol: "sparkles", tint: Theme.sky, keywords: "prune disk space") {
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(250))
                    model.showCleanup = true
                }
            },
        ]
        if store.endpoint?.name == "Colima" {
            list.append(Command(id: "colima-stop", title: "Stop Colima", subtitle: "Engine", symbol: "power", tint: .secondary, keywords: "vm engine") { store.stopColima() })
        }
        return list
    }

    private var ranked: [Command] {
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        let all = commands
        guard !needle.isEmpty else {
            return Array(all.filter { $0.id.hasPrefix("open-") || $0.id.hasPrefix("go-") || $0.id == "cleanup" }.prefix(40))
        }
        return all
            .compactMap { command -> (Command, Int)? in
                let score = Self.score(needle, in: command.title.lowercased(), extra: command.keywords.lowercased())
                return score.map { (command, $0) }
            }
            .sorted { $0.1 > $1.1 }
            .prefix(40)
            .map(\.0)
    }

    /// Prefix > word start > substring > in-order letters.
    static func score(_ needle: String, in title: String, extra: String) -> Int? {
        if title.hasPrefix(needle) { return 1000 - title.count }
        if title.contains(" " + needle) { return 800 - title.count }
        if title.contains(needle) { return 600 - title.count }
        if extra.contains(needle) { return 400 - title.count }
        var index = title.startIndex
        for character in needle {
            guard let found = title[index...].firstIndex(of: character) else { return nil }
            index = title.index(after: found)
        }
        return 200 - title.count
    }
}
