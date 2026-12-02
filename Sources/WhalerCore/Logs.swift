import Foundation

public enum LogStream: UInt8, Sendable, Hashable {
    case stdout = 1, stderr = 2
}

public struct LogLine: Sendable, Hashable {
    public let stream: LogStream
    public let timestamp: Date?
    public let text: String

    public init(stream: LogStream, timestamp: Date?, text: String) {
        self.stream = stream
        self.timestamp = timestamp
        self.text = text
    }
}

/// Turns the bytes of `/containers/{id}/logs` into lines.
///
/// Without a TTY, Docker multiplexes stdout and stderr into frames with an
/// 8-byte header (stream, 0, 0, 0, big-endian size). With a TTY the stream is
/// raw. When the caller doesn't know which, the first header decides.
public struct LogDemuxer: Sendable {
    public enum Framing: Sendable { case detect, multiplexed, raw }

    private var framing: Framing
    private let timestamps: Bool
    private var frames: [UInt8] = []
    private var partial: [LogStream: [UInt8]] = [:]

    public init(framing: Framing = .detect, timestamps: Bool) {
        self.framing = framing
        self.timestamps = timestamps
    }

    public mutating func feed(_ data: Data) -> [LogLine] {
        var lines: [LogLine] = []

        if framing == .raw {
            split(Array(data), stream: .stdout, into: &lines)
            return lines
        }

        frames.append(contentsOf: data)

        if framing == .detect {
            guard frames.count >= 8 else { return [] }
            let looksFramed = frames[0] <= 2 && frames[1] == 0 && frames[2] == 0 && frames[3] == 0
            framing = looksFramed ? .multiplexed : .raw
            if framing == .raw {
                let bytes = frames
                frames = []
                split(bytes, stream: .stdout, into: &lines)
                return lines
            }
        }

        var offset = 0
        while frames.count - offset >= 8 {
            let size = Int(frames[offset + 4]) << 24 | Int(frames[offset + 5]) << 16
                | Int(frames[offset + 6]) << 8 | Int(frames[offset + 7])
            guard frames.count - offset - 8 >= size else { break }
            let stream: LogStream = frames[offset] == 2 ? .stderr : .stdout
            split(frames[(offset + 8)..<(offset + 8 + size)], stream: stream, into: &lines)
            offset += 8 + size
        }
        frames.removeFirst(offset)
        return lines
    }

    /// Emits anything left without a trailing newline.
    public mutating func flush() -> [LogLine] {
        if framing == .detect, !frames.isEmpty {
            framing = .raw
            let bytes = frames
            frames = []
            var lines: [LogLine] = []
            split(bytes, stream: .stdout, into: &lines)
            partial[.stdout].map { if !$0.isEmpty { lines.append(makeLine($0[...], .stdout)) } }
            partial = [:]
            return lines
        }
        let lines = partial.compactMap { stream, bytes in
            bytes.isEmpty ? nil : makeLine(bytes[...], stream)
        }
        partial = [:]
        return lines
    }

    private mutating func split<C: Collection<UInt8>>(_ bytes: C, stream: LogStream, into lines: inout [LogLine]) where C.Index == Int {
        var start = bytes.startIndex
        var carry = partial[stream] ?? []
        while let newline = bytes[start...].firstIndex(of: 10) {
            if carry.isEmpty {
                lines.append(makeLine(bytes[start..<newline], stream))
            } else {
                carry.append(contentsOf: bytes[start..<newline])
                lines.append(makeLine(carry[...], stream))
                carry.removeAll(keepingCapacity: true)
            }
            start = newline + 1
        }
        carry.append(contentsOf: bytes[start...])
        partial[stream] = carry
    }

    private func makeLine<C: Collection<UInt8>>(_ bytes: C, _ stream: LogStream) -> LogLine {
        var text = String(decoding: bytes, as: UTF8.self)
        if text.hasSuffix("\r") { text.removeLast() }
        guard timestamps, let space = text.firstIndex(of: " "),
              let date = DockerDate.parse(text[..<space]) else {
            return LogLine(stream: stream, timestamp: nil, text: text)
        }
        return LogLine(stream: stream, timestamp: date, text: String(text[text.index(after: space)...]))
    }
}
