import ServiceManagement
import SwiftUI
import WhalerCore

struct SettingsView: View {
    @Environment(DockerStore.self) private var store
    @AppStorage("showMenuBarExtra") private var showMenuBarExtra = true
    @AppStorage("socketPath") private var socketPath = ""
    @AppStorage("logs.fontSize") private var logFontSize = 11.5
    @AppStorage("logs.tail") private var logTail = 1000
    @State private var openAtLogin = SMAppService.mainApp.status == .enabled

    private func setOpenAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            store.show("Couldn't change the login item: \(error.localizedDescription)")
        }
        openAtLogin = SMAppService.mainApp.status == .enabled
    }

    var body: some View {
        Form {
            Section("General") {
                Toggle("Open at login", isOn: Binding(
                    get: { openAtLogin },
                    set: { setOpenAtLogin($0) }
                ))
                Toggle("Show Whaler in the menu bar", isOn: $showMenuBarExtra)
            }

            Section {
                LabeledContent("Connected to") {
                    VStack(alignment: .trailing, spacing: 2) {
                        HStack(spacing: 6) {
                            Image(systemName: store.isConnected ? "circle.fill" : "circle")
                                .font(.system(size: 8, weight: .semibold))
                                .foregroundStyle(store.isConnected ? Theme.running : Theme.idle)
                            Text(store.isConnected ? (store.endpoint?.name ?? "Docker") : "Nothing")
                        }
                        if let path = store.endpoint?.path, store.isConnected {
                            Text(path).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
                LabeledContent("Socket") {
                    TextField("Socket", text: $socketPath, prompt: Text("Automatic"))
                        .labelsHidden()
                        .font(.callout.monospaced())
                        .multilineTextAlignment(.trailing)
                        .onSubmit { store.reconnect() }
                }
                let found = SocketLocator.endpoints()
                if !found.isEmpty {
                    LabeledContent("Found") {
                        HStack(spacing: 12) {
                            ForEach(found, id: \.path) { endpoint in
                                Button(endpoint.name) {
                                    socketPath = endpoint.path
                                    store.reconnect()
                                }
                                .buttonStyle(.link)
                                .help(endpoint.path)
                            }
                        }
                    }
                }
                HStack {
                    if !socketPath.isEmpty {
                        Button("Use Automatic") {
                            socketPath = ""
                            store.reconnect()
                        }
                    }
                    Spacer()
                    Button("Reconnect") { store.reconnect() }
                }
            } header: {
                Text("Engine")
            } footer: {
                Text("Automatic tries DOCKER_HOST, the active docker context, then Colima, Docker Desktop, OrbStack and /var/run/docker.sock.")
                    .foregroundStyle(.secondary)
            }

            Section("Logs") {
                Picker("History when opening", selection: $logTail) {
                    Text("200 lines").tag(200)
                    Text("1,000 lines").tag(1000)
                    Text("5,000 lines").tag(5000)
                    Text("20,000 lines").tag(20000)
                }
                LabeledContent("Font size") {
                    Stepper(value: $logFontSize, in: 9...18, step: 0.5) {
                        Text(String(format: "%.1f pt", logFontSize)).monospacedDigit()
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
    }
}
