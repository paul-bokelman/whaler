import AppKit
import SwiftUI
import WhalerCore

/// Owns one container's log stream. Lines arrive in bursts; they're
/// collected and handed to the view at most ~12 times a second.
@MainActor @Observable
final class LogSession {
    static let maxLines = 20_000

    private(set) var lines: [LogLine] = []
    /// Bumped when `lines` is replaced rather than appended to.
    private(set) var generation = 0
    private(set) var isLoading = true
    private(set) var error: String?

    @ObservationIgnored private var buffer: [LogLine] = []
    @ObservationIgnored private var flushScheduled = false

    func run(client: DockerClient?, id: String, tail: Int) async {
        lines = []
        buffer = []
        generation += 1
        isLoading = true
        error = nil
        guard let client else { return }
        do {
            for try await batch in client.logs(id, tail: tail) {
                append(batch)
            }
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
        flush()
        isLoading = false
    }

    func clear() {
        lines = []
        buffer = []
        generation += 1
    }

    private func append(_ batch: [LogLine]) {
        buffer += batch
        if isLoading {
            isLoading = false
        }
        guard !flushScheduled else { return }
        flushScheduled = true
        Task {
            try? await Task.sleep(for: .milliseconds(80))
            flush()
        }
    }

    private func flush() {
        flushScheduled = false
        guard !buffer.isEmpty else { return }
        lines += buffer
        buffer = []
        if lines.count > Self.maxLines {
            lines.removeFirst(lines.count - Self.maxLines * 3 / 4)
            generation += 1
        }
    }
}

struct LogsView: View {
    let container: ContainerSummary

    @Environment(DockerStore.self) private var store
    @State private var session = LogSession()
    @State private var filter = ""
    @State private var follow = true
    @State private var unseen = 0
    @State private var jumpRequest = 0
    @AppStorage("logs.timestamps") private var timestamps = false
    @AppStorage("logs.wrap") private var wrap = true
    @AppStorage("logs.fontSize") private var fontSize = 11.5
    @AppStorage("logs.tail") private var tail = 1000

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            LogTextView(
                lines: session.lines,
                generation: session.generation,
                filter: filter,
                showTimestamps: timestamps,
                wrap: wrap,
                fontSize: fontSize,
                jumpRequest: jumpRequest,
                follow: $follow,
                unseen: $unseen
            )
            .overlay {
                if session.lines.isEmpty {
                    if session.isLoading {
                        ProgressView().controlSize(.small)
                    } else if let error = session.error {
                        ContentUnavailableView("Logs unavailable", systemImage: "exclamationmark.triangle", description: Text(error))
                    } else {
                        ContentUnavailableView("No output yet", systemImage: "text.alignleft",
                                               description: Text(container.state == .running ? "New lines appear here as they're written." : "This container hasn't logged anything."))
                    }
                }
            }
            .overlay(alignment: .bottom) {
                if !follow {
                    Button {
                        jumpRequest += 1
                    } label: {
                        Label(unseen > 0 ? "\(unseen) new line\(unseen == 1 ? "" : "s")" : "Jump to latest", systemImage: "arrow.down")
                            .font(.callout.weight(.medium))
                            .monospacedDigit()
                    }
                    .buttonStyle(.glass)
                    .keyboardShortcut(.downArrow, modifiers: .command)
                    .padding(.bottom, 14)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.snappy(duration: 0.2), value: follow)
        }
        .task(id: "\(container.id)|\(container.state == .running)|\(tail)") {
            follow = true
            unseen = 0
            await session.run(client: store.client, id: container.id, tail: tail)
        }
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 5) {
                Image(systemName: "line.3.horizontal.decrease")
                    .foregroundStyle(.secondary)
                TextField("Filter lines", text: $filter)
                    .textFieldStyle(.plain)
                if !filter.isEmpty {
                    Button("Clear filter", systemImage: "xmark.circle.fill") { filter = "" }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.quaternary.opacity(0.6)))
            .frame(maxWidth: 280)

            Spacer()

            Toggle(isOn: $timestamps) { Label("Timestamps", systemImage: "clock") }
                .help("Show timestamps")
            Toggle(isOn: $wrap) { Label("Wrap", systemImage: "text.word.spacing") }
                .help("Wrap long lines")
            Button("Clear", systemImage: "trash") { session.clear() }
                .help("Clear the view (the container's logs are untouched)")
        }
        .toggleStyle(.button)
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .controlSize(.small)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
    }
}

/// TextKit 2 text view for logs: appends incrementally, keeps native
/// selection, ⌘F find and copy. Follows the tail until the user scrolls up.
struct LogTextView: NSViewRepresentable {
    let lines: [LogLine]
    let generation: Int
    let filter: String
    let showTimestamps: Bool
    let wrap: Bool
    let fontSize: Double
    let jumpRequest: Int
    @Binding var follow: Bool
    @Binding var unseen: Int

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        let textView = scrollView.documentView as! NSTextView
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = true
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 10, height: 10)
        textView.isAutomaticLinkDetectionEnabled = false
        textView.linkTextAttributes = [.underlineStyle: NSUnderlineStyle.single.rawValue, .cursor: NSCursor.pointingHand]
        scrollView.drawsBackground = false
        scrollView.autohidesScrollers = true

        let coordinator = context.coordinator
        coordinator.textView = textView
        coordinator.scrollView = scrollView
        scrollView.contentView.postsBoundsChangedNotifications = true
        coordinator.observer = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification, object: scrollView.contentView, queue: .main
        ) { [weak coordinator] _ in
            MainActor.assumeIsolated { coordinator?.userScrolled() }
        }
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        guard let textView = coordinator.textView, let storage = textView.textStorage else { return }

        coordinator.applyWrap(wrap)

        let key = Coordinator.RenderKey(generation: generation, filter: filter, timestamps: showTimestamps, fontSize: fontSize)
        coordinator.isUpdating = true
        if key != coordinator.key || lines.count < coordinator.rendered {
            coordinator.key = key
            let renderer = LogRenderer(filter: filter, timestamps: showTimestamps, fontSize: fontSize)
            storage.setAttributedString(renderer.render(lines[...]).string)
            coordinator.rendered = lines.count
            if follow { coordinator.scrollToEnd() }
        } else if lines.count > coordinator.rendered {
            let renderer = LogRenderer(filter: filter, timestamps: showTimestamps, fontSize: fontSize)
            let rendered = renderer.render(lines[coordinator.rendered...])
            coordinator.rendered = lines.count
            if rendered.count > 0 {
                storage.beginEditing()
                storage.append(rendered.string)
                storage.endEditing()
                if follow {
                    coordinator.scrollToEnd()
                } else {
                    let count = rendered.count
                    Task { @MainActor in unseen += count }
                }
            }
        }
        if jumpRequest != coordinator.jumpRequest {
            coordinator.jumpRequest = jumpRequest
            coordinator.scrollToEnd()
            Task { @MainActor in
                follow = true
                unseen = 0
            }
        }
        coordinator.isUpdating = false
    }

    static func dismantleNSView(_ scrollView: NSScrollView, coordinator: Coordinator) {
        if let observer = coordinator.observer { NotificationCenter.default.removeObserver(observer) }
    }

    @MainActor
    final class Coordinator {
        struct RenderKey: Equatable {
            var generation: Int
            var filter: String
            var timestamps: Bool
            var fontSize: Double
        }

        var parent: LogTextView?
        weak var textView: NSTextView?
        weak var scrollView: NSScrollView?
        nonisolated(unsafe) var observer: NSObjectProtocol?
        var key: RenderKey?
        var rendered = 0
        var jumpRequest = 0
        var isUpdating = false
        private var wraps: Bool?

        func scrollToEnd() {
            guard let textView else { return }
            textView.scrollToEndOfDocument(nil)
        }

        func userScrolled() {
            guard !isUpdating, let parent, let scrollView, let document = scrollView.documentView else { return }
            let visible = scrollView.contentView.bounds
            let atBottom = visible.maxY >= document.bounds.height - 6
            if atBottom != parent.follow {
                parent.follow = atBottom
                if atBottom { parent.unseen = 0 }
            }
        }

        func applyWrap(_ wrap: Bool) {
            guard wrap != wraps, let textView, let scrollView, let container = textView.textContainer else { return }
            wraps = wrap
            if wrap {
                scrollView.hasHorizontalScroller = false
                textView.isHorizontallyResizable = false
                container.widthTracksTextView = true
                textView.frame.size.width = scrollView.contentSize.width
            } else {
                scrollView.hasHorizontalScroller = true
                textView.isHorizontallyResizable = true
                textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
                container.widthTracksTextView = false
                container.size = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            }
        }
    }
}

/// Builds attributed text for log lines: ANSI colors when the app sent
/// them, otherwise a light touch of color on log levels, plus links.
struct LogRenderer {
    let filter: String
    let timestamps: Bool
    let fontSize: Double

    struct Output {
        let string: NSAttributedString
        let count: Int
    }

    private static let timeFormat = Date.FormatStyle()
        .hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(.twoDigits)
        .secondFraction(.fractional(3))

    func render(_ lines: ArraySlice<LogLine>) -> Output {
        let font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        let bold = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .semibold)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineHeightMultiple = 1.12
        // Wrapped continuation lines indent, so each entry's start stands out.
        paragraph.headIndent = fontSize * 2
        let base: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph]
        var stamp = base
        stamp[.foregroundColor] = NSColor.tertiaryLabelColor

        let needle = filter.trimmingCharacters(in: .whitespaces)
        let output = NSMutableAttributedString()
        var count = 0

        for line in lines {
            let plain = ANSIParser.strip(line.text)
            if !needle.isEmpty, plain.range(of: needle, options: [.caseInsensitive]) == nil { continue }
            count += 1

            if timestamps, let time = line.timestamp {
                output.append(NSAttributedString(string: time.formatted(Self.timeFormat) + "  ", attributes: stamp))
            }

            let start = output.length
            let spans = ANSIParser.parse(line.text)
            if spans.allSatisfy(\.style.isPlain) {
                output.append(NSAttributedString(string: plain, attributes: base))
                highlightLevel(in: output, from: start, text: plain, bold: bold)
            } else {
                for span in spans {
                    var attributes = base
                    if let color = span.style.foreground { attributes[.foregroundColor] = Self.color(color) }
                    if span.style.bold { attributes[.font] = bold }
                    if span.style.dim { attributes[.foregroundColor] = (attributes[.foregroundColor] as? NSColor ?? .labelColor).withAlphaComponent(0.6) }
                    if span.style.underline { attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue }
                    output.append(NSAttributedString(string: span.text, attributes: attributes))
                }
            }
            if !needle.isEmpty { highlightMatches(in: output, from: start, needle: needle) }
            if plain.contains("http") { linkify(output, from: start) }
            output.append(NSAttributedString(string: "\n", attributes: base))
        }
        return Output(string: output, count: count)
    }

    private static let levels: [(String, NSColor)] = [
        ("FATAL", .systemRed), ("PANIC", .systemRed), ("ERROR", .systemRed), ("CRITICAL", .systemRed),
        ("WARNING", .systemOrange), ("WARN", .systemOrange),
    ]

    private func highlightLevel(in output: NSMutableAttributedString, from start: Int, text: String, bold: NSFont) {
        let upperPrefix = text.prefix(160)
        for (level, color) in Self.levels {
            guard let range = upperPrefix.range(of: level) else { continue }
            let nsRange = NSRange(range, in: text)
            output.addAttributes([.foregroundColor: color, .font: bold], range: NSRange(location: start + nsRange.location, length: nsRange.length))
            return
        }
    }

    private func highlightMatches(in output: NSMutableAttributedString, from start: Int, needle: String) {
        let text = output.string as NSString
        var searchRange = NSRange(location: start, length: text.length - start)
        while true {
            let found = text.range(of: needle, options: .caseInsensitive, range: searchRange)
            guard found.location != NSNotFound else { break }
            output.addAttribute(.backgroundColor, value: NSColor.findHighlightColor.withAlphaComponent(0.55), range: found)
            let next = found.location + found.length
            searchRange = NSRange(location: next, length: text.length - next)
        }
    }

    private static let linkPattern = try! NSRegularExpression(pattern: #"https?://[^\s"'<>)\]]+"#)

    private func linkify(_ output: NSMutableAttributedString, from start: Int) {
        let range = NSRange(location: start, length: output.length - start)
        for match in Self.linkPattern.matches(in: output.string, range: range) {
            let raw = (output.string as NSString).substring(with: match.range)
            if let url = URL(string: raw) { output.addAttribute(.link, value: url, range: match.range) }
        }
    }

    private static let basic: [NSColor] = [
        .secondaryLabelColor, .systemRed, .systemGreen, .systemYellow,
        .systemBlue, .systemPurple, .systemCyan, .labelColor,
    ]

    static func color(_ color: ANSIColor) -> NSColor {
        switch color {
        case .basic(let index, let bright):
            let base = basic[max(0, min(7, index))]
            return bright ? base.blended(withFraction: 0.25, of: .white) ?? base : base
        case .palette(let index):
            if index < 16 { return Self.color(.basic(index % 8, bright: index >= 8)) }
            if index >= 232 {
                let level = CGFloat(8 + (index - 232) * 10) / 255
                return NSColor(white: level, alpha: 1)
            }
            let value = index - 16
            func channel(_ v: Int) -> CGFloat { v == 0 ? 0 : CGFloat(55 + v * 40) / 255 }
            return NSColor(srgbRed: channel(value / 36), green: channel(value / 6 % 6), blue: channel(value % 6), alpha: 1)
        case .rgb(let r, let g, let b):
            return NSColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1)
        }
    }
}
