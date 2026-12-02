import CryptoKit
import Foundation

public struct DockerEndpoint: Sendable, Hashable {
    public let path: String
    /// "Colima", "Docker Desktop", …
    public let name: String

    public init(path: String, name: String) {
        self.path = path
        self.name = name
    }
}

/// Finds the Docker engine socket: an explicit override, `DOCKER_HOST`, the
/// active `docker context`, then the usual places each runtime puts it.
public enum SocketLocator {
    public static func endpoints(
        override: String? = nil,
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> [DockerEndpoint] {
        if let override = override?.trimmingCharacters(in: .whitespaces), !override.isEmpty {
            let path = expand(override, home: home)
            return [DockerEndpoint(path: path, name: name(for: path))]
        }
        return candidates(home: home, environment: environment).filter { isSocket($0.path) }
    }

    public static func candidates(home: URL, environment: [String: String]) -> [DockerEndpoint] {
        var list: [DockerEndpoint] = []
        if let host = environment["DOCKER_HOST"], host.hasPrefix("unix://") {
            let path = String(host.dropFirst("unix://".count))
            list.append(DockerEndpoint(path: path, name: name(for: path)))
        }
        if let context = currentContextEndpoint(home: home) {
            list.append(context)
        }
        let known = [
            (".colima/default/docker.sock", "Colima"),
            (".config/colima/default/docker.sock", "Colima"),
            (".docker/run/docker.sock", "Docker Desktop"),
            (".orbstack/run/docker.sock", "OrbStack"),
            (".rd/docker.sock", "Rancher Desktop"),
        ]
        list += known.map { DockerEndpoint(path: home.appending(path: $0.0).path, name: $0.1) }
        list.append(DockerEndpoint(path: "/var/run/docker.sock", name: "Docker"))

        var seen = Set<String>()
        return list.filter { seen.insert($0.path).inserted }
    }

    /// The socket of the context `docker context use` selected, if any.
    static func currentContextEndpoint(home: URL) -> DockerEndpoint? {
        let dockerDir = home.appending(path: ".docker")
        struct Config: Decodable { let currentContext: String? }
        guard let data = try? Data(contentsOf: dockerDir.appending(path: "config.json")),
              let context = try? JSONDecoder().decode(Config.self, from: data).currentContext,
              !context.isEmpty, context != "default" else { return nil }

        let digest = SHA256.hash(data: Data(context.utf8)).map { String(format: "%02x", $0) }.joined()
        struct Meta: Decodable {
            struct Endpoint: Decodable { let Host: String? }
            let Endpoints: [String: Endpoint]?
        }
        let metaURL = dockerDir.appending(path: "contexts/meta/\(digest)/meta.json")
        guard let metaData = try? Data(contentsOf: metaURL),
              let host = try? JSONDecoder().decode(Meta.self, from: metaData).Endpoints?["docker"]?.Host,
              host.hasPrefix("unix://") else { return nil }
        let path = String(host.dropFirst("unix://".count))
        return DockerEndpoint(path: path, name: name(for: path))
    }

    public static func name(for path: String) -> String {
        switch true {
        case path.contains("colima"): "Colima"
        case path.contains(".docker/run"): "Docker Desktop"
        case path.contains("orbstack"): "OrbStack"
        case path.contains("/.rd/"): "Rancher Desktop"
        case path.contains("podman"): "Podman"
        default: "Docker"
        }
    }

    static func isSocket(_ path: String) -> Bool {
        var info = stat()
        return stat(path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFSOCK
    }

    static func expand(_ path: String, home: URL) -> String {
        var path = path
        if path.hasPrefix("unix://") { path = String(path.dropFirst("unix://".count)) }
        if path.hasPrefix("~") { path = home.path + path.dropFirst() }
        return path
    }
}
