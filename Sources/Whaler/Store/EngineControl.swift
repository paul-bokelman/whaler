import AppKit
import Foundation

/// Starts and stops the container runtime itself (Colima, or opens Docker Desktop).
enum EngineControl {
    static let colimaPath: String? = ["/opt/homebrew/bin/colima", "/usr/local/bin/colima"]
        .first { FileManager.default.isExecutableFile(atPath: $0) }

    static let dockerDesktopURL: URL? = {
        let url = URL(filePath: "/Applications/Docker.app")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }()

    static var hasColima: Bool { colimaPath != nil }

    static func startColima() async throws { try await runColima(["start"]) }
    static func stopColima() async throws { try await runColima(["stop"]) }

    static func openDockerDesktop() {
        guard let url = dockerDesktopURL else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    struct CommandError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// Runs colima off the main thread. GUI apps get a bare PATH, so give it
    /// the usual tool locations (it shells out to limactl and docker).
    private static func runColima(_ arguments: [String]) async throws {
        guard let colimaPath else { throw CommandError(message: "Colima isn't installed (brew install colima).") }
        try await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = URL(filePath: colimaPath)
            process.arguments = arguments
            var environment = ProcessInfo.processInfo.environment
            environment["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
            process.environment = environment
            let errorPipe = Pipe()
            process.standardError = errorPipe
            process.standardOutput = FileHandle.nullDevice
            try process.run()
            let errorData = errorPipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                let lines = String(decoding: errorData, as: UTF8.self).split(separator: "\n")
                let last = lines.last.map { String($0).replacingOccurrences(of: #"^.*msg=""#, with: "", options: .regularExpression).trimmingCharacters(in: CharacterSet(charactersIn: "\"")) }
                throw CommandError(message: last ?? "colima \(arguments.joined(separator: " ")) failed.")
            }
        }.value
    }
}
