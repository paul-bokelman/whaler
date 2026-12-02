#if DEBUG
import Foundation
import WhalerCore

/// Demo data for offscreen snapshots: two compose projects plus a few
/// standalone containers covering every status the UI draws.
struct Fixture {
    let engine: EngineInfo
    let containers: [ContainerSummary]
    let images: [ImageSummary]
    let volumes: [Volume]
    let volumeUsage: [String: Volume.Usage]
    let diskUsage: DiskUsage
    let samples: [String: [StatsSample]]

    func detail(for id: String) throws -> ContainerDetail {
        let container = containers.first { $0.id == id }
        let json = """
        {"Id":"\(id)","Name":"/\(container?.name ?? "web")","RestartCount":0,
         "State":{"Status":"running","Running":true,"StartedAt":"\(ISO8601DateFormatter().string(from: .now.addingTimeInterval(-7200)))","Health":{"Status":"healthy","FailingStreak":0}},
         "Config":{"Image":"\(container?.image ?? "")","Cmd":["node","server.js"],"Entrypoint":["docker-entrypoint.sh"],"WorkingDir":"/app","Tty":false,
           "Env":["NODE_ENV=production","PORT=3000","DATABASE_URL=postgres://shop:hunter2@postgres:5432/shop","STRIPE_SECRET_KEY=sk_test_123","LOG_LEVEL=info"]},
         "HostConfig":{"RestartPolicy":{"Name":"unless-stopped"},"NetworkMode":"shop_default"},
         "Mounts":[{"Type":"volume","Name":"shop_uploads","Source":"/var/lib/docker/volumes/shop_uploads/_data","Destination":"/app/uploads","RW":true},
                   {"Type":"bind","Source":"/Users/demo/shop/config","Destination":"/app/config","RW":false}],
         "NetworkSettings":{"Networks":{"shop_default":{"IPAddress":"172.18.0.4","Gateway":"172.18.0.1"}}}}
        """
        return try JSONDecoder().decode(ContainerDetail.self, from: Data(json.utf8))
    }

    func logs(for id: String) -> AsyncThrowingStream<[LogLine], Error> {
        let start = Date.now.addingTimeInterval(-300)
        let raw: [(LogStream, String)] = [
            (.stdout, "\u{1B}[32m✓\u{1B}[0m Compiled successfully in 1.84s"),
            (.stdout, "Server listening on http://0.0.0.0:3000"),
            (.stdout, "INFO  [db] connected to postgres://postgres:5432/shop (pool=10)"),
            (.stdout, "GET /api/products 200 12.4ms"),
            (.stdout, "GET /api/products/42 200 4.1ms"),
            (.stdout, "POST /api/cart 201 18.9ms"),
            (.stderr, "WARN  [cache] redis latency 182ms above threshold (150ms)"),
            (.stdout, "GET /api/cart 200 3.2ms"),
            (.stdout, "\u{1B}[36m[worker]\u{1B}[0m job 8812 \u{1B}[1msend-receipt\u{1B}[0m done in 220ms"),
            (.stderr, "ERROR [payments] card declined for order 1043: insufficient_funds"),
            (.stdout, "GET /healthz 200 0.6ms"),
            (.stdout, "GET /api/products?page=2 200 9.8ms"),
            (.stdout, "INFO  docs at https://shop.example.dev/docs"),
        ]
        let lines = (0..<6).flatMap { round in
            raw.enumerated().map { index, entry in
                LogLine(stream: entry.0, timestamp: start.addingTimeInterval(Double(round * raw.count + index) * 3.7), text: entry.1)
            }
        }
        return AsyncThrowingStream { continuation in
            continuation.yield(lines)
            continuation.finish()
        }
    }

    // MARK: - Building

    static func make() -> Fixture {
        let now = Int(Date.now.timeIntervalSince1970)
        func compose(_ project: String, _ service: String) -> String {
            #"{"com.docker.compose.project":"\#(project)","com.docker.compose.service":"\#(service)","com.docker.compose.project.working_dir":"/Users/demo/\#(project)"}"#
        }
        func port(_ published: Int, _ target: Int) -> String {
            #"{"IP":"127.0.0.1","PrivatePort":\#(target),"PublicPort":\#(published),"Type":"tcp"}"#
        }
        func container(_ id: String, _ name: String, _ image: String, _ state: String, _ status: String,
                       ports: [String] = [], labels: String = "{}", mounts: String = "[]", age: Int = 86400) -> String {
            #"{"Id":"\#(id)","Names":["/\#(name)"],"Image":"\#(image)","ImageID":"sha256:\#(image.hashValue.magnitude)","Command":"","Created":\#(now - age),"State":"\#(state)","Status":"\#(status)","Ports":[\#(ports.joined(separator: ","))],"Labels":\#(labels),"Mounts":\#(mounts)}"#
        }
        let vol = { (name: String) in #"[{"Type":"volume","Name":"\#(name)","Source":"","Destination":"/data","RW":true}]"# }

        let containersJSON = "[" + [
            container("c01", "shop-web-1", "nginx:1.27-alpine", "running", "Up 2 hours", ports: [port(8080, 80)], labels: compose("shop", "web")),
            container("c02", "shop-api-1", "ghcr.io/acme/shop-api:2.4.1", "running", "Up 2 hours (healthy)", ports: [port(3000, 3000)], labels: compose("shop", "api"), mounts: vol("shop_uploads")),
            container("c03", "shop-worker-1", "ghcr.io/acme/shop-api:2.4.1", "running", "Up 2 hours", labels: compose("shop", "worker")),
            container("c04", "shop-postgres-1", "postgres:17", "running", "Up 2 hours (healthy)", ports: [port(5432, 5432)], labels: compose("shop", "postgres"), mounts: vol("shop_pgdata")),
            container("c05", "shop-redis-1", "redis:7-alpine", "running", "Up 2 hours (healthy)", ports: [port(6379, 6379)], labels: compose("shop", "redis")),
            container("c06", "shop-migrate-1", "ghcr.io/acme/shop-api:2.4.1", "exited", "Exited (0) 2 hours ago", labels: compose("shop", "migrate")),
            container("c07", "blog-ghost-1", "ghost:5", "running", "Up 14 minutes (unhealthy)", ports: [port(2368, 2368)], labels: compose("blog", "ghost"), mounts: vol("blog_content")),
            container("c08", "blog-mysql-1", "mysql:8.4", "paused", "Up 3 days (Paused)", labels: compose("blog", "mysql"), mounts: vol("blog_mysql")),
            container("c09", "registry", "registry:2", "running", "Up 5 days", ports: [port(5000, 5000)], mounts: vol("registry_data")),
            container("c10", "playwright-runner", "mcr.microsoft.com/playwright:v1.49.0", "exited", "Exited (1) 40 minutes ago"),
            container("c11", "minio", "minio/minio:latest", "restarting", "Restarting (1) 8 seconds ago", ports: [port(9000, 9000)]),
        ].joined(separator: ",") + "]"
        let containers = try! JSONDecoder().decode([ContainerSummary].self, from: Data(containersJSON.utf8))

        // Images: link ImageIDs to the containers above.
        let imageSpecs: [(String, Int64, Int)] = [
            ("ghcr.io/acme/shop-api:2.4.1", 1_120_000_000, 3), ("postgres:17", 438_000_000, 1),
            ("mcr.microsoft.com/playwright:v1.49.0", 2_310_000_000, 1), ("ghost:5", 571_000_000, 1),
            ("mysql:8.4", 603_000_000, 1), ("nginx:1.27-alpine", 48_000_000, 1), ("redis:7-alpine", 41_000_000, 1),
            ("registry:2", 25_000_000, 1), ("minio/minio:latest", 172_000_000, 1),
            ("node:22-bookworm", 1_090_000_000, 0), ("python:3.13-slim", 152_000_000, 0),
        ]
        let imagesJSON = "[" + imageSpecs.enumerated().map { index, spec in
            let id = spec.2 > 0 ? "sha256:\(spec.0.hashValue.magnitude)" : "sha256:unused\(index)"
            return #"{"Id":"\#(id)","RepoTags":["\#(spec.0)"],"Created":\#(now - 86400 * (index * 4 + 1)),"Size":\#(spec.1),"Containers":\#(spec.2)}"#
        }.joined(separator: ",") + #",{"Id":"sha256:dangling1","RepoTags":null,"Created":\#(now - 86400 * 30),"Size":388000000,"Containers":0}]"#
        let images = try! JSONDecoder().decode([ImageSummary].self, from: Data(imagesJSON.utf8))

        let volumeSpecs: [(String, String?, Int64, Int)] = [
            ("shop_pgdata", "shop", 356_000_000, 1), ("shop_uploads", "shop", 1_240_000_000, 1),
            ("blog_mysql", "blog", 212_000_000, 1), ("blog_content", "blog", 88_000_000, 1),
            ("registry_data", nil, 640_000_000, 1), ("old_elastic_data", nil, 2_100_000_000, 0),
            (String(repeating: "3f9a", count: 16), nil, 67_000_000, 0),
        ]
        let volumesJSON = "[" + volumeSpecs.map { spec in
            let labels = spec.1.map { #"{"com.docker.compose.project":"\#($0)"}"# } ?? "{}"
            return #"{"Name":"\#(spec.0)","Driver":"local","Mountpoint":"/var/lib/docker/volumes/\#(spec.0)/_data","CreatedAt":"2026-11-02T10:00:00Z","Labels":\#(labels),"UsageData":{"Size":\#(spec.2),"RefCount":\#(spec.3)}}"#
        }.joined(separator: ",") + "]"
        let volumes = try! JSONDecoder().decode([Volume].self, from: Data(volumesJSON.utf8))
        var usage: [String: Volume.Usage] = [:]
        for volume in volumes { usage[volume.name] = volume.usage }

        let diskJSON = """
        {"LayersSize":6758000000,"Images":\(imagesJSON),
         "Containers":[{"Id":"c06","State":"exited","SizeRw":2100000},{"Id":"c10","State":"exited","SizeRw":412000000},{"Id":"c02","State":"running","SizeRw":64000000}],
         "Volumes":\(volumesJSON),
         "BuildCache":[{"ID":"a","Size":3400000000,"InUse":false,"Shared":false},{"ID":"b","Size":900000000,"InUse":true,"Shared":false}]}
        """
        let disk = try! JSONDecoder().decode(DiskUsage.self, from: Data(diskJSON.utf8))

        let engine = try! JSONDecoder().decode(EngineInfo.self, from: Data(#"{"ServerVersion":"29.5.2","NCPU":6,"MemTotal":8338604032,"OperatingSystem":"Ubuntu 24.04"}"#.utf8))

        // Smooth, plausible load curves per running container.
        let profiles: [String: (cpu: Double, swing: Double, memory: Double, net: Double)] = [
            "c01": (1.5, 1.2, 14e6, 40_000), "c02": (18, 12, 212e6, 220_000), "c03": (72, 35, 388e6, 30_000),
            "c04": (6, 5, 166e6, 90_000), "c05": (0.8, 0.6, 9e6, 25_000), "c07": (3, 2, 245e6, 8_000),
            "c09": (0.2, 0.2, 21e6, 1_000),
        ]
        var samples: [String: [StatsSample]] = [:]
        let end = Date.now
        for (id, profile) in profiles {
            var rx: Int64 = 0, tx: Int64 = 0, read: Int64 = 0, write: Int64 = 0
            samples[id] = (0..<90).map { tick in
                let t = Double(tick)
                let seed = Double(id.hashValue % 97)
                let wave = sin(t / 7 + seed) * 0.6 + sin(t / 2.3 + seed * 2) * 0.4
                let burst = tick % 23 == 0 ? 1.6 : 1
                rx += Int64(profile.net * (1 + wave * 0.5) * burst)
                tx += Int64(profile.net * 0.6 * (1 - wave * 0.4))
                read += Int64(profile.net * 0.2 * max(0, wave))
                write += Int64(profile.net * 0.35 * burst)
                return StatsSample(
                    time: end.addingTimeInterval(t - 89),
                    cpuPercent: max(0, profile.cpu + wave * profile.swing) * burst,
                    memoryUsed: Int64(profile.memory * (1 + t / 900 + wave * 0.02)),
                    memoryLimit: id == "c03" ? 512_000_000 : 8_338_604_032,
                    networkRx: rx, networkTx: tx, blockRead: read, blockWrite: write,
                    pids: 12
                )
            }
        }

        return Fixture(engine: engine, containers: containers, images: images, volumes: volumes,
                       volumeUsage: usage, diskUsage: disk, samples: samples)
    }
}
#endif
