import Foundation

public struct DockerRequest: Sendable {
    public var method: String
    public var path: String
    public var body: Data?
    /// Read timeout for the whole response; nil for long-lived streams.
    public var timeout: TimeInterval?

    public init(method: String = "GET", path: String, body: Data? = nil, timeout: TimeInterval? = 60) {
        self.method = method
        self.path = path
        self.body = body
        self.timeout = timeout
    }

    func serialized() -> Data {
        var head = "\(method) \(path) HTTP/1.1\r\nHost: docker\r\nUser-Agent: Whaler\r\nConnection: close\r\n"
        if let body {
            head += "Content-Type: application/json\r\nContent-Length: \(body.count)\r\n"
        } else if method != "GET" {
            head += "Content-Length: 0\r\n"
        }
        head += "\r\n"
        var data = Data(head.utf8)
        if let body { data.append(body) }
        return data
    }
}

/// Speaks HTTP/1.1 to the Docker engine over its Unix socket.
/// One connection per request; streams run on their own thread and stop
/// when the consumer stops iterating.
public final class DockerTransport: Sendable {
    public let socketPath: String

    public init(socketPath: String) {
        self.socketPath = socketPath
    }

    /// Raw response events for one request.
    public func events(for request: DockerRequest) -> AsyncThrowingStream<HTTPEvent, Error> {
        let path = socketPath
        let (stream, continuation) = AsyncThrowingStream<HTTPEvent, Error>.makeStream()
        let holder = SocketHolder()
        continuation.onTermination = { _ in holder.cancel() }

        let thread = Thread {
            do {
                let socket = try UnixSocket(path: path, timeout: request.timeout)
                guard holder.adopt(socket) else { return continuation.finish() }
                try socket.write(request.serialized())

                var parser = HTTPResponseParser()
                let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: 64 * 1024, alignment: 1)
                defer { buffer.deallocate() }

                while !parser.isComplete {
                    let count = try socket.read(into: buffer)
                    let events = count == 0
                        ? try parser.finish()
                        : try parser.feed(UnsafeRawBufferPointer(start: buffer.baseAddress, count: count))
                    for event in events { continuation.yield(event) }
                    if count == 0 { break }
                }
                continuation.finish()
            } catch {
                continuation.finish(throwing: holder.isCancelled ? CancellationError() : error)
            }
        }
        thread.name = "whaler.docker.socket"
        thread.qualityOfService = .utility
        thread.start()
        return stream
    }

    /// Sends a request and collects the whole body. Throws `.api` for HTTP errors.
    @discardableResult
    public func send(_ request: DockerRequest) async throws -> Data {
        var status = 0
        var body = Data()
        for try await event in events(for: request) {
            switch event {
            case .head(let head): status = head.status
            case .body(let data): body.append(data)
            case .end: break
            }
        }
        guard status != 0 else { throw DockerError.malformedResponse("no response") }
        guard status < 400 else { throw DockerError.api(status: status, message: Self.message(from: body)) }
        return body
    }

    /// Body bytes of a long-lived response, as they arrive.
    public func stream(_ request: DockerRequest) -> AsyncThrowingStream<Data, Error> {
        let events = events(for: request)
        let (stream, continuation) = AsyncThrowingStream<Data, Error>.makeStream()
        let task = Task {
            var status = 0
            var errorBody = Data()
            do {
                for try await event in events {
                    switch event {
                    case .head(let head): status = head.status
                    case .body(let data):
                        if status >= 400 { errorBody.append(data) } else { continuation.yield(data) }
                    case .end: break
                    }
                }
                if status >= 400 { throw DockerError.api(status: status, message: Self.message(from: errorBody)) }
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
        }
        continuation.onTermination = { _ in task.cancel() }
        return stream
    }

    static func message(from body: Data) -> String {
        struct Message: Decodable { let message: String }
        if let decoded = try? JSONDecoder().decode(Message.self, from: body) { return decoded.message }
        return String(decoding: body, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Socket

private final class SocketHolder: @unchecked Sendable {
    private let lock = NSLock()
    private var socket: UnixSocket?
    private var cancelled = false

    var isCancelled: Bool { lock.withLock { cancelled } }

    /// Returns false if the request was cancelled before the socket connected.
    func adopt(_ socket: UnixSocket) -> Bool {
        lock.withLock {
            if cancelled { socket.shutdown(); return false }
            self.socket = socket
            return true
        }
    }

    func cancel() {
        lock.withLock {
            cancelled = true
            socket?.shutdown()
        }
    }
}

final class UnixSocket: @unchecked Sendable {
    private let fd: Int32

    init(path: String, timeout: TimeInterval?) throws {
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw DockerError.io(errno) }

        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        if let timeout {
            var tv = timeval(tv_sec: Int(timeout), tv_usec: Int32((timeout - floor(timeout)) * 1_000_000))
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        }

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else {
            Darwin.close(fd)
            throw DockerError.connect(path: path, code: ENAMETOOLONG)
        }
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: bytes)
            raw[bytes.count] = 0
        }
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)

        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0 else {
            let code = errno
            Darwin.close(fd)
            throw DockerError.connect(path: path, code: code)
        }
        self.fd = fd
    }

    func write(_ data: Data) throws {
        try data.withUnsafeBytes { raw in
            var offset = 0
            while offset < raw.count {
                let sent = Darwin.send(fd, raw.baseAddress! + offset, raw.count - offset, 0)
                if sent < 0 {
                    if errno == EINTR { continue }
                    throw DockerError.io(errno)
                }
                offset += sent
            }
        }
    }

    /// Blocking read; 0 means the stream ended.
    func read(into buffer: UnsafeMutableRawBufferPointer) throws -> Int {
        while true {
            let count = Darwin.recv(fd, buffer.baseAddress, buffer.count, 0)
            if count >= 0 { return count }
            switch errno {
            case EINTR: continue
            case EAGAIN: throw DockerError.timedOut
            default: throw DockerError.io(errno)
            }
        }
    }

    /// Unblocks a pending read from another thread.
    func shutdown() {
        Darwin.shutdown(fd, SHUT_RDWR)
    }

    deinit {
        Darwin.close(fd)
    }
}
