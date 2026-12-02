import AppKit
import Charts
import SwiftUI
import WhalerCore

// MARK: - Status

/// Shape + color, never color alone (see `ContainerSummary.statusSymbol`).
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
                Image(systemName: container.statusSymbol)
                    .font(.system(size: symbolSize, weight: .semibold))
                    .foregroundStyle(container.statusColor)
                    .symbolEffect(.rotate, options: .repeating, isActive: isTransitioning && !reduceMotion)
                    .shadow(color: container.state == .running && container.health != .unhealthy
                            ? container.statusColor.opacity(0.5) : .clear, radius: 3)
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
        container.statusSymbol == "circle.fill" ? size * 0.72 : size
    }
}

/// One small segment per container, worst first, so a group's health reads
/// at a glance even when it is collapsed.
struct StatusStrip: View {
    let containers: [ContainerSummary]
    var segmentWidth: CGFloat = 7
    var height: CGFloat = 5

    var body: some View {
        HStack(spacing: 1.5) {
            ForEach(containers.sorted { ($0.severity, $0.state.isActive ? 1 : 0) > ($1.severity, $1.state.isActive ? 1 : 0) }) { container in
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(container.state.isActive || container.severity > 0 ? AnyShapeStyle(container.statusColor) : AnyShapeStyle(Theme.track))
                    .overlay {
                        if !container.state.isActive && container.severity == 0 {
                            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                                .strokeBorder(.secondary.opacity(0.45), lineWidth: 0.75)
                        }
                    }
                    .frame(width: segmentWidth, height: height)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("\(containers.count { $0.state == .running }) of \(containers.count) running")
    }
}

/// Kept for places that want the state as a word.
struct StatusCapsule: View {
    let container: ContainerSummary
    var pending: ContainerAction?

    var body: some View {
        Text(pending?.progressLabel ?? container.statusLabel)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(Theme.track))
            .contentTransition(.opacity)
    }
}

// MARK: - Bars

/// A thin capacity bar: neutral track, colored fill anchored at zero.
/// `fraction == nil` draws an empty track (unknown / no limit).
struct MicroBar: View {
    let fraction: Double?
    var tint: Color = Theme.memory
    var height: CGFloat = 4
    /// Optional reference mark (0...1), e.g. a soft limit.
    var marker: Double?

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.track)
                if let fraction, fraction > 0 {
                    Capsule()
                        .fill(tint)
                        .frame(width: max(height, min(1, fraction) * width))
                }
                if let marker {
                    Rectangle()
                        .fill(.secondary)
                        .frame(width: 1, height: height + 4)
                        .offset(x: min(1, marker) * width - 0.5)
                }
            }
            .frame(height: height)
            .frame(maxHeight: .infinity)
        }
        .frame(height: max(height, marker == nil ? height : height + 4))
        .animation(.smooth(duration: 0.35), value: fraction)
        .accessibilityHidden(true)
    }
}

/// Parts of a whole in one horizontal bar (2pt gaps between segments).
/// Each segment can carry a lighter "portion" (e.g. reclaimable space).
struct StackedBar: View {
    struct Segment: Identifiable {
        let id: String
        let value: Double
        let color: Color
        /// 0...1 of `value` drawn solid; the rest is drawn light.
        var emphasis: Double = 1
    }

    let segments: [Segment]
    var height: CGFloat = 10
    var total: Double?

    var body: some View {
        GeometryReader { proxy in
            let visible = segments.filter { $0.value > 0 }
            let sum = max(total ?? visible.reduce(0) { $0 + $1.value }, 1)
            let gaps = CGFloat(max(0, visible.count - 1)) * 2
            let usable = max(0, proxy.size.width - gaps)
            HStack(spacing: 2) {
                ForEach(visible) { segment in
                    let width = max(3, usable * segment.value / sum)
                    ZStack(alignment: .leading) {
                        Rectangle().fill(segment.color.opacity(0.32))
                        Rectangle().fill(segment.color)
                            .frame(width: width * min(1, max(0, segment.emphasis)))
                    }
                    .frame(width: width)
                }
                Spacer(minLength: 0)
            }
            .background(Theme.track)
            .clipShape(RoundedRectangle(cornerRadius: min(4, height / 2), style: .continuous))
        }
        .frame(height: height)
        .animation(.smooth(duration: 0.4), value: segments.map(\.value))
        .accessibilityHidden(true)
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

/// Word-sized trend: area + line over a fixed time window, clipped to its
/// frame, with a dot on the latest value. The y-axis starts at a fixed top
/// (`minimumTop`) and only grows past it, so idle stays flat and rows
/// using the same top compare honestly.
struct Sparkline: View {
    let points: [ContainerMetrics.Point]
    let value: KeyPath<ContainerMetrics.Point, Double>
    var color: Color = Theme.cpu
    var minimumTop: Double = 100
    var lineWidth: CGFloat = 1.25
    var showsEndDot = true
    /// Dashed reference line (e.g. a memory limit or one full core).
    var reference: Double?

    var body: some View {
        let window = Sparkline.window(points)
        let visible = points.filter { $0.time >= window.lowerBound }
        let peak = visible.map { $0[keyPath: value] }.max() ?? 0
        let top = max(minimumTop, Self.niceCeiling(peak * 1.1), reference.map { $0 * 1.1 } ?? 0)
        Chart {
            ForEach(visible) { point in
                AreaMark(x: .value("Time", point.time), y: .value("Value", point[keyPath: value]))
                    .foregroundStyle(LinearGradient(colors: [color.opacity(0.28), color.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                    .interpolationMethod(.monotone)
                LineMark(x: .value("Time", point.time), y: .value("Value", point[keyPath: value]))
                    .foregroundStyle(color)
                    .lineStyle(StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
                    .interpolationMethod(.monotone)
            }
            if let reference, reference < top {
                RuleMark(y: .value("Reference", reference))
                    .foregroundStyle(.secondary.opacity(0.6))
                    .lineStyle(StrokeStyle(lineWidth: 0.75, dash: [2, 2]))
            }
            if showsEndDot, let last = visible.last {
                PointMark(x: .value("Time", last.time), y: .value("Value", last[keyPath: value]))
                    .foregroundStyle(color)
                    .symbolSize(lineWidth * 9)
            }
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartLegend(.hidden)
        .chartXScale(domain: window, range: .plotDimension(padding: 0))
        .chartYScale(domain: 0...top)
        .chartPlotStyle { $0.clipped() }
        .transaction { $0.animation = nil }
        .accessibilityHidden(true)
    }

    /// The last `capacity` seconds ending at the newest sample.
    static func window(_ points: [ContainerMetrics.Point]) -> ClosedRange<Date> {
        let end = points.last?.time ?? .now
        return end.addingTimeInterval(-Double(ContainerMetrics.capacity - 1))...end
    }

    /// Rounds up to 1, 2, 2.5 or 5 × 10ⁿ so the scale changes rarely.
    static func niceCeiling(_ value: Double) -> Double {
        guard value > 0 else { return 1 }
        let magnitude = pow(10, (log10(value)).rounded(.down))
        for step in [1.0, 2, 2.5, 5, 10] where step * magnitude >= value { return step * magnitude }
        return 10 * magnitude
    }
}

/// Two directions on one baseline: `up` above (in / read), `down` mirrored
/// below (out / write). One shared scale, so the halves compare.
struct MirroredSparkline: View {
    let points: [ContainerMetrics.Point]
    let up: KeyPath<ContainerMetrics.Point, Double>
    let down: KeyPath<ContainerMetrics.Point, Double>
    var colors: (up: Color, down: Color) = (Theme.netIn, Theme.netOut)
    var minimumTop: Double = 10_000
    var lineWidth: CGFloat = 1.25

    var body: some View {
        let window = Sparkline.window(points)
        let visible = points.filter { $0.time >= window.lowerBound }
        let peak = visible.map { max($0[keyPath: up], $0[keyPath: down]) }.max() ?? 0
        let top = max(minimumTop, Sparkline.niceCeiling(peak * 1.1))
        Chart {
            ForEach(visible) { point in
                AreaMark(x: .value("Time", point.time), y: .value("Up", point[keyPath: up]), series: .value("Direction", "up"))
                    .foregroundStyle(colors.up.opacity(0.22))
                    .interpolationMethod(.monotone)
                LineMark(x: .value("Time", point.time), y: .value("Up", point[keyPath: up]), series: .value("Direction", "up"))
                    .foregroundStyle(colors.up)
                    .lineStyle(StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
                    .interpolationMethod(.monotone)
                AreaMark(x: .value("Time", point.time), y: .value("Down", -point[keyPath: down]), series: .value("Direction", "down"))
                    .foregroundStyle(colors.down.opacity(0.22))
                    .interpolationMethod(.monotone)
                LineMark(x: .value("Time", point.time), y: .value("Down", -point[keyPath: down]), series: .value("Direction", "down"))
                    .foregroundStyle(colors.down)
                    .lineStyle(StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
                    .interpolationMethod(.monotone)
            }
            RuleMark(y: .value("Zero", 0))
                .foregroundStyle(.secondary.opacity(0.35))
                .lineStyle(StrokeStyle(lineWidth: 0.5))
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartLegend(.hidden)
        .chartXScale(domain: window, range: .plotDimension(padding: 0))
        .chartYScale(domain: -top...top)
        .chartPlotStyle { $0.clipped() }
        .transaction { $0.animation = nil }
        .accessibilityHidden(true)
    }
}

/// A legend swatch: a short colored line next to text-colored words.
struct LegendKey: View {
    let color: Color
    let text: String

    var body: some View {
        HStack(spacing: 4) {
            Capsule().fill(color).frame(width: 10, height: 3)
            Text(text).foregroundStyle(.secondary)
        }
        .font(.caption)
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
