import Foundation
import Observation
import WhalerCore

enum SidebarItem: Hashable {
    case containers
    case project(String)
    case images
    case volumes
}

enum DetailTab: String, CaseIterable, Identifiable {
    case logs, stats, inspect

    var id: String { rawValue }

    var title: String {
        switch self {
        case .logs: "Logs"
        case .stats: "Stats"
        case .inspect: "Inspect"
        }
    }

    var symbol: String {
        switch self {
        case .logs: "text.alignleft"
        case .stats: "waveform.path.ecg"
        case .inspect: "info.circle"
        }
    }
}

enum ContainerFilter: String, CaseIterable, Identifiable {
    case all, running, stopped

    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

/// Navigation and selection for the main window, shared with menu commands
/// and the command palette.
@MainActor @Observable
final class WindowModel {
    static let shared = WindowModel()

    var sidebar: SidebarItem = .containers
    var containerSelection = Set<String>()
    var imageSelection = Set<String>()
    var volumeSelection = Set<String>()
    var search = ""
    var showPalette = false
    var showCleanup = false
    /// Container ids waiting for "Remove" confirmation.
    var removalRequest: [String] = []

    var filter: ContainerFilter = ContainerFilter(rawValue: UserDefaults.standard.string(forKey: "containerFilter") ?? "") ?? .all {
        didSet { UserDefaults.standard.set(filter.rawValue, forKey: "containerFilter") }
    }

    var detailTab: DetailTab = DetailTab(rawValue: UserDefaults.standard.string(forKey: "detailTab") ?? "") ?? .logs {
        didSet { UserDefaults.standard.set(detailTab.rawValue, forKey: "detailTab") }
    }

    /// Compose groups the user folded; persisted across launches.
    var collapsedGroups: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "collapsedGroups") ?? []) {
        didSet { UserDefaults.standard.set(Array(collapsedGroups), forKey: "collapsedGroups") }
    }

    var selectedContainerIDs: [String] { Array(containerSelection) }

    func show(container id: String, tab: DetailTab? = nil) {
        if case .project = sidebar {} else { sidebar = .containers }
        search = ""
        filter = .all
        containerSelection = [id]
        if let tab { detailTab = tab }
    }

    func requestRemoval(_ ids: [String]) {
        removalRequest = ids
    }
}
