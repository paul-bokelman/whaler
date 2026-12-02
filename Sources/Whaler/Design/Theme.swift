import AppKit
import SwiftUI
import WhalerCore

/// Whaler's palette: ocean blues for the brand, a small status set, and a
/// four-hue data palette. Text always stays in system label colors; color
/// goes on marks (glyphs, bars, lines), never on numbers.
enum Theme {
    static let ocean = Color(red: 0x1D / 255, green: 0x63 / 255, blue: 0xED / 255)
    static let sky = Color(red: 0x24 / 255, green: 0x96 / 255, blue: 0xED / 255)
    static let deep = Color(red: 0x0B / 255, green: 0x2A / 255, blue: 0x6B / 255)

    static let brandGradient = LinearGradient(colors: [sky, ocean], startPoint: .top, endPoint: .bottom)

    // MARK: Status (reserved: never used for data series)

    static let running = Color(red: 0.20, green: 0.78, blue: 0.47)
    static let warning = Color(red: 0.98, green: 0.62, blue: 0.10)
    static let failure = Color(red: 0.94, green: 0.33, blue: 0.31)
    static let paused = Color(red: 0.42, green: 0.50, blue: 0.98)
    static let idle = Color.secondary.opacity(0.55)

    // MARK: Data series
    // Validated (dataviz validate_palette.js): CPU/memory and in/out pairs pass
    // CVD and normal-vision separation in both modes; dark steps are their own.

    static let cpu = adaptive(light: 0x257DE0, dark: 0x338CED)
    static let memory = adaptive(light: 0xD6357A, dark: 0xE24D8B)
    /// Network in / disk read.
    static let netIn = adaptive(light: 0x00B894, dark: 0x00A888)
    /// Network out / disk write.
    static let netOut = adaptive(light: 0xF47230, dark: 0xE76624)

    /// Neutral track behind bars and gauges.
    static let track = Color.primary.opacity(0.08)

    static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                           green: CGFloat((hex >> 8) & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        })
    }

    /// Memory against a real limit: calm until it's nearly full.
    static func memoryTint(_ fraction: Double) -> Color {
        fraction >= 0.95 ? failure : fraction >= 0.8 ? warning : memory
    }
}

extension ContainerSummary {
    /// Filled = live, hollow = stopped, triangle = degraded, octagon = error.
    var statusSymbol: String {
        switch state {
        case .running:
            switch health {
            case .unhealthy: "exclamationmark.triangle.fill"
            case .starting: "circle.dashed"
            case .healthy: "checkmark.circle.fill"
            case .none: "circle.fill"
            }
        case .paused: "pause.circle.fill"
        case .restarting: "arrow.trianglehead.2.clockwise.rotate.90"
        case .removing: "minus.circle.fill"
        case .dead: "xmark.octagon.fill"
        case .exited: exitedWithError ? "xmark.octagon.fill" : "stop.circle"
        case .created, .unknown: "circle.dashed"
        }
    }

    var statusColor: Color {
        switch state {
        case .running:
            switch health {
            case .unhealthy: Theme.warning
            case .starting: Theme.idle
            default: Theme.running
            }
        case .paused: Theme.paused
        case .restarting, .removing: Theme.warning
        case .dead: Theme.failure
        case .exited: exitedWithError ? Theme.failure : Theme.idle
        case .created, .unknown: Theme.idle
        }
    }

    /// Short state word, e.g. for accessibility and the detail header.
    var statusLabel: String {
        switch state {
        case .running:
            switch health {
            case .unhealthy: "Unhealthy"
            case .starting: "Starting"
            case .healthy: "Healthy"
            case .none: "Running"
            }
        case .exited: exitCode.map { "Exited (\($0))" } ?? "Exited"
        default: state.rawValue.capitalized
        }
    }

    /// One line that says what's going on: "Healthy · up 2h",
    /// "Exited (1) · 40m ago", "Restarting · 8s ago".
    var stateSentence: String {
        guard let age else { return statusLabel }
        switch state {
        case .running, .paused: return "\(statusLabel) · up \(age)"
        default: return "\(statusLabel) · \(age)"
        }
    }
}

extension ContainerGroup {
    /// The worst member decides the group's color.
    var worst: ContainerSummary? { containers.max { $0.severity < $1.severity } }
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
