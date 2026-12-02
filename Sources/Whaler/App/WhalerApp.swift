import AppKit
import ServiceManagement
import SwiftUI
import WhalerCore

@main
enum Main {
    @MainActor static func main() throws {
        let arguments = CommandLine.arguments
        if let index = arguments.firstIndex(of: "--render-icon"), arguments.count > index + 1 {
            try IconRenderer.renderIconset(to: URL(filePath: arguments[index + 1]))
            return
        }
        #if DEBUG
        if let index = arguments.firstIndex(of: "--snapshots"), arguments.count > index + 1 {
            Snapshots.run(directory: arguments[index + 1], filter: arguments.count > index + 2 ? arguments[index + 2] : nil)
            return
        }
        #endif
        WhalerApp.main()
    }
}

/// Keeps Whaler alive in the menu bar after the main window closes
/// (SwiftUI otherwise quits a single-window app with its last window).
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // First run of an installed copy: open at login by default (toggle in Settings).
        if Bundle.main.bundlePath.hasPrefix("/Applications"), !UserDefaults.standard.bool(forKey: "didSetUpLoginItem") {
            UserDefaults.standard.set(true, forKey: "didSetUpLoginItem")
            try? SMAppService.mainApp.register()
        }

        // Opened at login (or relaunched quietly after an update): stay in
        // the menu bar instead of opening the window.
        let event = NSAppleEventManager.shared().currentAppleEvent
        let atLogin = event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        guard atLogin || WhalerApp.launchedInBackground else { return }
        DispatchQueue.main.async {
            for window in NSApp.windows where window.identifier?.rawValue.contains("main") == true {
                window.close()
            }
        }
    }
}

struct WhalerApp: App {
    /// `--background`: start in the menu bar only (used by build-app.sh --install).
    static let launchedInBackground = CommandLine.arguments.contains("--background")

    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var store = DockerStore.shared
    @AppStorage("showMenuBarExtra") private var showMenuBarExtra = true

    init() {
        DockerStore.shared.start()
    }

    var body: some Scene {
        Window("Whaler", id: "main") {
            MainWindow()
                .environment(store)
                .frame(minWidth: 900, minHeight: 520)
        }
        .defaultSize(width: 1240, height: 780)
        .defaultLaunchBehavior(WhalerApp.launchedInBackground ? .suppressed : .automatic)
        .commands { WhalerCommands(store: store) }

        MenuBarExtra(isInserted: $showMenuBarExtra) {
            MenuBarView()
                .environment(store)
        } label: {
            MenuBarLabel(store: store)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsScene {
                SettingsView()
                    .environment(store)
            }
        }
    }
}

struct WhalerCommands: Commands {
    let store: DockerStore
    private var model: WindowModel { WindowModel.shared }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {}

        CommandMenu("Container") {
            let ids = model.selectedContainerIDs
            let selected = ids.compactMap { store.container($0) }
            let inContainers: Bool = {
                switch model.sidebar {
                case .containers, .project: true
                default: false
                }
            }()
            let enabled = inContainers && !selected.isEmpty

            Button("Start", systemImage: "play.fill") { store.perform(.start, on: ids) }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!enabled || !selected.contains { !$0.state.isActive })
            Button("Stop", systemImage: "stop.fill") { store.perform(.stop, on: ids) }
                .keyboardShortcut(".", modifiers: .command)
                .disabled(!enabled || !selected.contains { $0.state.isActive })
            Button("Restart", systemImage: "arrow.clockwise") { store.perform(.restart, on: ids) }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(!enabled || !selected.contains { $0.state.isActive })
            Divider()
            Button("Show Logs", systemImage: "text.alignleft") { model.detailTab = .logs }
                .keyboardShortcut("1", modifiers: [.command, .option])
            Button("Show Stats", systemImage: "waveform.path.ecg") { model.detailTab = .stats }
                .keyboardShortcut("2", modifiers: [.command, .option])
            Button("Show Inspector", systemImage: "info.circle") { model.detailTab = .inspect }
                .keyboardShortcut("3", modifiers: [.command, .option])
            Divider()
            Button("Remove…", systemImage: "trash") { model.requestRemoval(ids) }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(!enabled)
        }

        CommandGroup(after: .sidebar) {
            Button("Containers") { model.sidebar = .containers }.keyboardShortcut("1")
            Button("Images") { model.sidebar = .images }.keyboardShortcut("2")
            Button("Volumes") { model.sidebar = .volumes }.keyboardShortcut("3")
            Divider()
            Button("Command Palette…") { model.showPalette = true }.keyboardShortcut("k")
            Button("Clean Up…") { model.showCleanup = true }
                .keyboardShortcut("u", modifiers: [.command, .shift])
                .disabled(!store.isConnected)
            Divider()
        }
    }
}

