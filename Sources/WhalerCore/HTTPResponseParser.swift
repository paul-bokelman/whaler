import Foundation

public struct HTTPResponseHead: Equatable, Sendable {
    public var status: Int
    public var reason: String
    /// Header names are lowercased.
    public var headers: [String: String]
}

public enum HTTPEvent: Equatable, Sendable {
    case head(HTTPResponseHead)
    case body(Data)
    case end
}

/// Incremental HTTP/1.1 response parser. Feed it bytes as they arrive in any
/// split; it emits the head, body pieces (chunked encoding removed) and the end.
public struct HTTPResponseParser: Sendable {
    private enum State: Equatable {
        case head, chunkSize, chunkData(Int), chunkEnd, trailer, fixed(Int), untilClose, done
    }

    private var state: State = .head
    private var buffer: [UInt8] = []
    private var position = 0

    public init() {}

    public var isComplete: Bool { state == .done }

    public mutating func feed(_ bytes: some Sequence<UInt8>) throws -> [HTTPEvent] {
        buffer.append(contentsOf: bytes)
        var events: [HTTPEvent] = []

        parsing: while true {
            switch state {
            case .head:
                guard let end = find(Self.blankLine) else { break parsing }
                let head = try Self.parseHead(buffer[position..<end])
                position = end + 4
                events.append(.head(head))
                if (100..<200).contains(head.status) || head.status == 204 || head.status == 304 {
                    state = .done
                    events.append(.end)
                } else if head.headers["transfer-encoding"]?.lowercased().contains("chunked") == true {
                    state = .chunkSize
                } else if let length = head.headers["content-length"].flatMap({ Int($0.trimmingCharacters(in: .whitespaces)) }) {
                    if length == 0 {
                        state = .done
                        events.append(.end)
                    } else {
                        state = .fixed(length)
                    }
                } else {
                    state = .untilClose
                }

            case .chunkSize:
                guard let end = find(Self.lineEnd) else { break parsing }
                let line = String(decoding: buffer[position..<end], as: UTF8.self)
                position = end + 2
                let hex = line.split(separator: ";", maxSplits: 1).first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
                guard let size = Int(hex, radix: 16), size >= 0 else {
                    throw DockerError.malformedResponse("bad chunk size")
                }
                state = size == 0 ? .trailer : .chunkData(size)

            case .chunkData(let remaining):
                let count = min(remaining, buffer.count - position)
                guard count > 0 else { break parsing }
                events.append(.body(Data(buffer[position..<position + count])))
                position += count
                state = remaining == count ? .chunkEnd : .chunkData(remaining - count)

            case .chunkEnd:
                guard buffer.count - position >= 2 else { break parsing }
                position += 2
                state = .chunkSize

            case .trailer:
                guard let end = find(Self.lineEnd) else { break parsing }
                let blank = end == position
                position = end + 2
                if blank {
                    state = .done
                    events.append(.end)
                }

            case .fixed(let remaining):
                let count = min(remaining, buffer.count - position)
                guard count > 0 else { break parsing }
                events.append(.body(Data(buffer[position..<position + count])))
                position += count
                if remaining == count {
                    state = .done
                    events.append(.end)
                } else {
                    state = .fixed(remaining - count)
                }

            case .untilClose:
                if buffer.count > position {
                    events.append(.body(Data(buffer[position...])))
                    position = buffer.count
                }
                break parsing

            case .done:
                break parsing
            }
        }

        compact()
        return events
    }

    /// Call when the connection closes.
    public mutating func finish() throws -> [HTTPEvent] {
        switch state {
        case .done:
            return []
        case .untilClose:
            state = .done
            return [.end]
        case .head:
            throw DockerError.malformedResponse("connection closed before a response")
        default:
            throw DockerError.malformedResponse("connection closed mid-response")
        }
    }

    // MARK: - Helpers

    private static let lineEnd: [UInt8] = [13, 10]
    private static let blankLine: [UInt8] = [13, 10, 13, 10]

    private func find(_ pattern: [UInt8]) -> Int? {
        let last = buffer.count - pattern.count
        guard last >= position else { return nil }
        var index = position
        outer: while index <= last {
            for offset in 0..<pattern.count where buffer[index + offset] != pattern[offset] {
                index += 1
                continue outer
            }
            return index
        }
        return nil
    }

    private mutating func compact() {
        if position == buffer.count {
            buffer.removeAll(keepingCapacity: true)
            position = 0
        } else if position > 64 * 1024 {
            buffer.removeFirst(position)
            position = 0
        }
    }

    private static func parseHead(_ bytes: ArraySlice<UInt8>) throws -> HTTPResponseHead {
        let text = String(decoding: bytes, as: UTF8.self)
        var lines = text.components(separatedBy: "\r\n")
        guard !lines.isEmpty else { throw DockerError.malformedResponse("empty head") }
        let statusLine = lines.removeFirst().split(separator: " ", maxSplits: 2)
        guard statusLine.count >= 2, statusLine[0].hasPrefix("HTTP/"), let status = Int(statusLine[1]) else {
            throw DockerError.malformedResponse("bad status line")
        }
        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[name] = value
        }
        return HTTPResponseHead(status: status, reason: statusLine.count > 2 ? String(statusLine[2]) : "", headers: headers)
    }
}

/// Splits a byte stream into newline-terminated lines (JSON-lines streams).
public struct LineSplitter: Sendable {
    private var pending: [UInt8] = []

    public init() {}

    public mutating func feed(_ data: Data) -> [Data] {
        pending.append(contentsOf: data)
        var lines: [Data] = []
        var start = 0
        while let newline = pending[start...].firstIndex(of: 10) {
            lines.append(Data(pending[start..<newline]))
            start = newline + 1
        }
        pending.removeFirst(start)
        return lines
    }
}
