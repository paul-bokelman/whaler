import AppKit
import SwiftUI

/// Whaler is a menu bar app (LSUIElement). While one of its windows is open
/// it becomes a regular app, so the window can come to the front, take
/// focus and show in the Dock and ⌘-Tab; with none open it goes back to
/// living in the menu bar only.
@MainActor
enum AppPresence {
    private static var visible: Set<String> = []
    private static weak var settingsWindow: NSWindow?

    static func shown(_ id: String) {
        visible.insert(id)
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
    }

    static func hidden(_ id: String) {
        visible.remove(id)
        if visible.isEmpty { NSApp.setActivationPolicy(.accessory) }
    }

    /// Opens Settings in front of everything, even when clicked from the
    /// menu bar popover of an app that isn't active.
    static func showSettings(using openSettings: OpenSettingsAction) {
        shown("settings")
        openSettings()
        NSApp.activate()
        // The window may not exist until the next turn of the run loop.
        DispatchQueue.main.async { bringSettingsForward() }
    }

    fileprivate static func register(settings window: NSWindow) {
        settingsWindow = window
        bringSettingsForward()
    }

    private static func bringSettingsForward() {
        guard let window = settingsWindow else { return }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }
}

/// The Settings scene's root: tracks presence and finds its window.
struct SettingsScene<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .background(WindowFinder { AppPresence.register(settings: $0) })
            .onAppear { AppPresence.shown("settings") }
            .onDisappear { AppPresence.hidden("settings") }
    }
}

/// Hands back the NSWindow hosting a view once it's attached.
private struct WindowFinder: NSViewRepresentable {
    let found: @MainActor (NSWindow) -> Void

    func makeNSView(context: Context) -> FinderView {
        let view = FinderView()
        view.found = found
        return view
    }

    func updateNSView(_ view: FinderView, context: Context) {}

    final class FinderView: NSView {
        var found: (@MainActor (NSWindow) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { found?(window) }
        }
    }
}
