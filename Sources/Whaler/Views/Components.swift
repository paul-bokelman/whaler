import AppKit
import Charts
import SwiftUI
import WhalerCore

// MARK: - Status

/// Color plus shape, never color alone: filled dot running, hollow stopped,
/// glyphs for paused / restarting / failing.
struct StatusIndicator: View {
    let container: ContainerSummary
    var pending: ContainerAction?
    var size: CGFloat = 11

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if pending != nil {
                ProgressView().controlSize(.mini)
            } else {
                Image(systemName: symbol)
                    .font(.system(size: symbolSize, weight: .semibold))
                    .foregroundStyle(container.statusColor)
                    .symbolEffect(.pulse, options: .repeating, isActive: isTransitioning && !reduceMotion)
                    .shadow(color: container.state == .running ? container.statusColor.opacity(0.55) : .clear, radius: 3)
            }
        }
        .frame(width: size + 4, height: size + 4)
        .accessibilityElement()
        .accessibilityLabel(pending?.progressLabel ?? container.statusLabel)
    }

    private var isTransitioning: Bool {
        container.state == .restarting || (container.state == .running && container.health == .starting)
    }

    private var symbolSize: CGFloat {
        symbol == "circle.fill" || symbol == "circle" ? size * 0.78 : size
    }

    private var symbol: String {
        switch container.state {
        case .running:
            switch container.health {
            case .unhealthy: "exclamationmark.circle.fill"
            default: "circle.fill"
            }
        case .paused: "pause.circle.fill"
        case .restarting: "arrow.clockwise.circle.fill"
        case .removing: "minus.circle.fill"
        case .dead: "xmark.circle.fill"
        case .exited: container.exitedWithError ? "xmark.circle.fill" : "circle"
        case .created, .unknown: "circle.dashed"
        }
    }
}

struct StatusCapsule: View {
    let container: ContainerSummary
    var pending: ContainerAction?

    var body: some View {
        Text(pending?.progressLabel ?? container.statusLabel)
            .font(.caption.weight(.semibold))
            .foregroundStyle(pending == nil ? container.statusColor : .secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill((pending == nil ? container.statusColor : .secondary).opacity(0.14)))
            .contentTransition(.opacity)
    }
}

// MARK: - Chips

struct PortChip: View {
    let port: PortMapping
    @Environment(DockerStore.self) private var store

    var body: some View {
        let published = port.publicPort ?? port.privatePort
        Button {
            store.open(port: published)
        } label: {
            HStack(spacing: 2) {
                Text(verbatim: ":\(published)")
                    .monospacedDigit()
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 7, weight: .heavy))
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(Theme.sky)
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(Capsule().fill(Theme.sky.opacity(0.13)))
        }
        .buttonStyle(.plain)
        .help("Open http://localhost:\(published) (container port \(port.privatePort)/\(port.type))")
        .contextMenu {
            Button("Copy localhost:\(published)", systemImage: "doc.on.doc") {
                store.copy("localhost:\(published)", label: "address")
            }
        }
    }
}

struct InfoChip: View {
    let symbol: String
    let text: String

    var body: some View {
        Label {
            Text(text).lineLimit(1)
        } icon: {
            Image(systemName: symbol).imageScale(.small)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 7)
        .padding(.vertical, 2.5)
        .background(Capsule().fill(.quaternary.opacity(0.6)))
    }
}

// MARK: - Live numbers

/// A live number in a fixed-width slot so neighbours never shift.
struct LiveValue: View {
    let text: String
    var width: CGFloat
    var style: HierarchicalShapeStyle = .secondary

    var body: some View {
        Text(text)
            .monospacedDigit()
            .foregroundStyle(style)
            .frame(width: width, alignment: .trailing)
            .lineLimit(1)
    }
}

/// Minimal area+line chart for rows and cards.
struct Sparkline: View {
    let points: [ContainerMetrics.Point]
    let value: KeyPath<ContainerMetrics.Point, Double>
    var color: Color = Theme.cpu
    /// Smallest top of the y-axis, so idle containers stay visually idle.
    var floor: Double = 5
    var lineWidth: CGFloat = 1.25

    var body: some View {
        let peak = points.map { $0[keyPath: value] }.max() ?? 0
        let top = Self.niceCeiling(max(floor, peak * 1.15))
        let end = points.last?.time ?? .now
        Chart(points) { point in
            AreaMark(x: .value("Time", point.time), y: .value("Value", point[keyPath: value]))
                .foregroundStyle(LinearGradient(colors: [color.opacity(0.32), color.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                .interpolationMethod(.monotone)
            LineMark(x: .value("Time", point.time), y: .value("Value", point[keyPath: value]))
                .foregroundStyle(color)
                .lineStyle(StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
                .interpolationMethod(.monotone)
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartLegend(.hidden)
        .chartXScale(domain: max(points.first?.time ?? end, end.addingTimeInterval(-Double(ContainerMetrics.capacity)))...end)
        .chartYScale(domain: 0...top)
        .accessibilityHidden(true)
    }

    /// Rounds up to 1, 2 or 5 × 10ⁿ so the scale changes rarely.
    static func niceCeiling(_ value: Double) -> Double {
        guard value > 0 else { return 1 }
        let magnitude = pow(10, (log10(value)).rounded(.down))
        for step in [1.0, 2, 2.5, 5, 10] where step * magnitude >= value { return step * magnitude }
        return 10 * magnitude
    }
}

// MARK: - Feedback

struct ToastOverlay: View {
    @Environment(DockerStore.self) private var store

    var body: some View {
        VStack {
            Spacer()
            if let toast = store.toast {
                HStack(spacing: 8) {
                    Image(systemName: toast.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(toast.isError ? Theme.failure : Theme.running)
                    Text(toast.text)
                        .lineLimit(3)
                        .multilineTextAlignment(.leading)
                }
                .font(.callout)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .glassEffect(.regular, in: .capsule)
                .onTapGesture { store.toast = nil }
                .padding(.bottom, 18)
                .padding(.horizontal, 24)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.25), value: store.toast)
        .allowsHitTesting(store.toast != nil)
    }
}

/// The one place the brand gets loud: empty and offline states.
struct WhaleEmptyState<Actions: View>: View {
    let title: String
    let message: String
    @ViewBuilder var actions: Actions

    var body: some View {
        ContentUnavailableView {
            VStack(spacing: 14) {
                WhaleShape()
                    .fill(Theme.brandGradient, style: FillStyle(eoFill: true))
                    .frame(width: 72, height: 56)
                    .shadow(color: Theme.ocean.opacity(0.25), radius: 10, y: 4)
                Text(title)
            }
        } description: {
            Text(message)
        } actions: {
            actions
        }
    }
}

extension WhaleEmptyState where Actions == EmptyView {
    init(title: String, message: String) {
        self.init(title: title, message: message) { EmptyView() }
    }
}

// MARK: - Visibility

/// Reports whether the hosting window is actually on screen (not closed,
/// minimized or fully covered), so live stats only run while visible.
struct VisibilityReporter: NSViewRepresentable {
    let onChange: @MainActor (Bool) -> Void

    func makeNSView(context: Context) -> ReporterView {
        let view = ReporterView()
        view.onChange = onChange
        return view
    }

    func updateNSView(_ view: ReporterView, context: Context) {
        view.onChange = onChange
    }

    static func dismantleNSView(_ view: ReporterView, coordinator: ()) {
        view.report(false)
    }

    final class ReporterView: NSView {
        var onChange: (@MainActor (Bool) -> Void)?
        private var observers: [NSObjectProtocol] = []
        private var last: Bool?
        /// Occlusion notifications aren't always posted (e.g. while the app
        /// is inactive), so re-check cheaply as a backstop.
        private var timer: Timer?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            timer?.invalidate()
            timer = nil
            guard let window else { return report(false) }

            let timer = Timer(timeInterval: 1.5, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.evaluate(closing: false) }
            }
            timer.tolerance = 0.5
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer

            let names: [Notification.Name] = [
                NSWindow.didChangeOcclusionStateNotification, NSWindow.willCloseNotification,
                NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification,
                NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification,
            ]
            for name in names {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] note in
                    let closing = note.name == NSWindow.willCloseNotification
                    MainActor.assumeIsolated { self?.evaluate(closing: closing) }
                })
            }
            evaluate(closing: false)
        }

        func evaluate(closing: Bool) {
            guard let window, !closing else { return report(false) }
            report(window.isVisible && !window.isMiniaturized && window.occlusionState.contains(.visible))
        }

        func report(_ visible: Bool) {
            guard visible != last else { return }
            last = visible
            onChange?(visible)
        }
    }
}
