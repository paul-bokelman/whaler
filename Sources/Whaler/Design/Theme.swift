import SwiftUI
import WhalerCore

/// Whaler's palette: ocean blues for the brand, calm status colors, and
/// system colors for everything else so light/dark and accessibility settings
/// keep working.
enum Theme {
    static let ocean = Color(red: 0x1D / 255, green: 0x63 / 255, blue: 0xED / 255)
    static let sky = Color(red: 0x24 / 255, green: 0x96 / 255, blue: 0xED / 255)
    static let deep = Color(red: 0x0B / 255, green: 0x2A / 255, blue: 0x6B / 255)

    static let brandGradient = LinearGradient(colors: [sky, ocean], startPoint: .top, endPoint: .bottom)

    static let running = Color(red: 0.20, green: 0.78, blue: 0.47)
    static let warning = Color(red: 0.98, green: 0.68, blue: 0.16)
    static let failure = Color(red: 0.94, green: 0.33, blue: 0.31)
    static let idle = Color.secondary.opacity(0.55)

    static let cpu = sky
    static let memory = Color(red: 0.55, green: 0.42, blue: 0.98)
    static let netIn = Color(red: 0.16, green: 0.75, blue: 0.82)
    static let netOut = Color(red: 0.98, green: 0.55, blue: 0.27)
}

extension ContainerSummary {
    var statusColor: Color {
        switch state {
        case .running:
            switch health {
            case .unhealthy: Theme.failure
            case .starting: Theme.warning
            default: Theme.running
            }
        case .paused, .restarting, .removing: Theme.warning
        case .dead: Theme.failure
        case .exited: exitedWithError ? Theme.failure : Theme.idle
        case .created, .unknown: Theme.idle
        }
    }

    /// Short label for the status capsule.
    var statusLabel: String {
        switch state {
        case .running:
            switch health {
            case .unhealthy: "Unhealthy"
            case .starting: "Starting"
            default: "Running"
            }
        case .exited: exitCode.map { "Exited (\($0))" } ?? "Exited"
        default: state.rawValue.capitalized
        }
    }
}

enum Format {
    static func bytes(_ value: Int64) -> String {
        value.formatted(.byteCount(style: .memory, spellsOutZero: false))
    }

    static func rate(_ bytesPerSecond: Double) -> String {
        Int64(max(0, bytesPerSecond)).formatted(.byteCount(style: .decimal, spellsOutZero: false)) + "/s"
    }

    static func percent(_ value: Double) -> String {
        value < 10 ? String(format: "%.1f%%", value) : String(format: "%.0f%%", value)
    }
}
