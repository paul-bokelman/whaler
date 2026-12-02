#if DEBUG
import AppKit
import SwiftUI

/// `swift run Whaler --snapshots <dir> [scene-filter]` renders every surface
/// with fixture data to PNGs, light and dark, without disturbing the user: the
/// app never activates, and each window sits below the desktop wallpaper where
/// the window server still composites it for `screencapture -l`.
@MainActor
enum Snapshots {
    struct Scene {
        let name: String
        let size: CGSize
        let setUp: @MainActor () -> Void
        let view: @MainActor () -> AnyView
        /// Capture the whole window (titlebar + toolbar), not just content.
        var fullWindow = true
    }

    static func run(directory: String, filter: String?) {
        let app = NSApplication.shared
        // Accessory: may own windows, never activates or shows in the Dock.
        app.setActivationPolicy(.accessory)

        let store = DockerStore.shared
        store.loadFixture(Fixture.make())
        let model = WindowModel.shared
        let output = URL(filePath: directory)
        try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

        let main = CGSize(width: 1280, height: 800)
        func window(_ setUp: @escaping @MainActor () -> Void) -> (setUp: @MainActor () -> Void, view: @MainActor () -> AnyView) {
            (setUp, { AnyView(MainWindow().environment(store)) })
        }
        func select(_ id: String, _ tab: DetailTab) -> @MainActor () -> Void {
            { model.sidebar = .containers; model.search = ""; model.filter = .all; model.containerSelection = [id]; model.detailTab = tab }
        }

        var scenes: [Scene] = [
            Scene(name: "containers-logs", size: main, setUp: select("c02", .logs), view: window {}.view),
            Scene(name: "containers-stats", size: main, setUp: select("c03", .stats), view: window {}.view),
            Scene(name: "containers-inspect", size: main, setUp: select("c02", .inspect), view: window {}.view),
            Scene(name: "containers-narrow", size: CGSize(width: 940, height: 600), setUp: select("c03", .stats), view: window {}.view),
            Scene(name: "containers-multi", size: main, setUp: { select("", .logs)(); model.containerSelection = ["c01", "c02", "c07", "c08", "c10", "c11"] }, view: window {}.view),
            Scene(name: "containers-empty", size: main, setUp: { select("", .logs)(); model.containerSelection = [] }, view: window {}.view),
            Scene(name: "project", size: main, setUp: { model.sidebar = .project("shop"); model.containerSelection = ["c04"]; model.detailTab = .stats }, view: window {}.view),
            Scene(name: "images", size: main, setUp: { model.sidebar = .images; model.imageSelection = [store.images[0].id] }, view: window {}.view),
            Scene(name: "volumes", size: main, setUp: { model.sidebar = .volumes; model.volumeSelection = ["shop_pgdata"] }, view: window {}.view),
            Scene(name: "menu", size: CGSize(width: 360, height: 0), setUp: {}, view: { AnyView(MenuBarView().environment(store)) }, fullWindow: false),
            Scene(name: "cleanup", size: CGSize(width: 540, height: 0), setUp: {}, view: { AnyView(CleanupView().environment(store)) }, fullWindow: false),
            Scene(name: "palette", size: CGSize(width: 560, height: 0), setUp: {}, view: { AnyView(CommandPalette().environment(store)) }, fullWindow: false),
            Scene(name: "settings", size: CGSize(width: 520, height: 0), setUp: {}, view: { AnyView(SettingsView().environment(store)) }, fullWindow: false),
        ]
        if let filter { scenes = scenes.filter { $0.name.contains(filter) } }

        Task { @MainActor in
            for scene in scenes {
                for appearance in [NSAppearance.Name.darkAqua, .aqua] {
                    scene.setUp()
                    let suffix = appearance == .darkAqua ? "dark" : "light"
                    let url = output.appending(path: "\(scene.name)-\(suffix).png")
                    await render(scene, appearance: appearance, to: url)
                    print("wrote \(url.path)")
                }
            }
            exit(0)
        }
        app.run()
    }

    /// A window AppKit won't pull back onto a screen.
    private final class OffscreenWindow: NSWindow {
        override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    private static func render(_ scene: Scene, appearance: NSAppearance.Name, to url: URL) async {
        let content = scene.view()
            .background(scene.fullWindow ? AnyShapeStyle(.clear) : AnyShapeStyle(.background))
        let host = NSHostingView(rootView: content)
        let style: NSWindow.StyleMask = scene.fullWindow
            ? [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            : [.borderless]
        var size = scene.size
        if size.height == 0 {
            host.frame.size.width = size.width
            host.layoutSubtreeIfNeeded()
            size.height = max(80, host.fittingSize.height)
        }
        // Below the desktop wallpaper: the window server composites it (so
        // materials and glass render for real) but nobody can see or click it.
        let window = OffscreenWindow(contentRect: CGRect(origin: CGPoint(x: 0, y: 0), size: size),
                                     styleMask: style, backing: .buffered, defer: false)
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) - 1)
        window.collectionBehavior = [.transient, .ignoresCycle, .canJoinAllSpaces]
        window.ignoresMouseEvents = true
        window.hasShadow = scene.fullWindow
        window.appearance = NSAppearance(named: appearance)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()

        // Let SwiftUI settle: lists, charts and async loads.
        try? await Task.sleep(for: .milliseconds(1200))

        let capture = Process()
        capture.executableURL = URL(filePath: "/usr/sbin/screencapture")
        capture.arguments = ["-x", "-o", "-l", "\(window.windowNumber)", url.path]
        capture.standardError = FileHandle.nullDevice
        try? capture.run()
        capture.waitUntilExit()
        // The very first window can take a beat to reach the window server.
        for _ in 0..<5 where capture.terminationStatus != 0 {
            try? await Task.sleep(for: .milliseconds(500))
            let retry = Process()
            retry.executableURL = capture.executableURL
            retry.arguments = capture.arguments
            retry.standardError = FileHandle.nullDevice
            try? retry.run()
            retry.waitUntilExit()
            if retry.terminationStatus == 0 { break }
        }
        window.orderOut(nil)
        window.close()
    }
}
#endif
