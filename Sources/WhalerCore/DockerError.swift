import Foundation

public enum DockerError: LocalizedError, Sendable, Equatable {
    /// No socket answered on any known path.
    case noEngine
    case connect(path: String, code: Int32)
    case io(Int32)
    case timedOut
    case malformedResponse(String)
    /// The engine answered with an HTTP error; `message` is Docker's own text.
    case api(status: Int, message: String)

    public var errorDescription: String? {
        switch self {
        case .noEngine:
            "No running Docker engine found."
        case .connect(let path, let code):
            "Can't connect to \(path): \(String(cString: strerror(code)))."
        case .io(let code):
            "Socket error: \(String(cString: strerror(code)))."
        case .timedOut:
            "Docker didn't answer in time."
        case .malformedResponse(let detail):
            "Unexpected response from Docker (\(detail))."
        case .api(_, let message):
            message.isEmpty ? "Docker reported an error." : message.prefix(1).uppercased() + message.dropFirst()
        }
    }
}
