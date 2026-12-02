import Foundation
import Testing
@testable import WhalerCore

@Suite("HTTP parsing")
struct HTTPTests {
    /// Feeds the bytes one at a time to prove the parser copes with any split.
    func parse(_ raw: String, byteByByte: Bool = true) throws -> (status: Int, body: String, ended: Bool) {
        var parser = HTTPResponseParser()
        var events: [HTTPEvent] = []
        let bytes = Array(raw.utf8)
        if byteByByte {
            for byte in bytes { events += try parser.feed([byte]) }
        } else {
            events += try parser.feed(bytes)
        }
        var status = 0
        var body = Data()
        var ended = false
        for event in events {
            switch event {
            case .head(let head): status = head.status
            case .body(let data): body.append(data)
            case .end: ended = true
            }
        }
        return (status, String(decoding: body, as: UTF8.self), ended)
    }

    @Test func contentLength() throws {
        let result = try parse("HTTP/1.1 200 OK\r\nContent-Length: 2\r\nApi-Version: 1.47\r\n\r\nOK")
        #expect(result.status == 200)
        #expect(result.body == "OK")
        #expect(result.ended)
    }

    @Test(arguments: [true, false])
    func chunked(byteByByte: Bool) throws {
        let raw = "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n5\r\nhello\r\n7;ext=1\r\n, world\r\n0\r\n\r\n"
        let result = try parse(raw, byteByByte: byteByByte)
        #expect(result.body == "hello, world")
        #expect(result.ended)
    }

    @Test func noContent() throws {
        let result = try parse("HTTP/1.1 204 No Content\r\nServer: Docker\r\n\r\n")
        #expect(result.status == 204)
        #expect(result.ended)
    }

    @Test func badChunkSizeThrows() {
        #expect(throws: DockerError.self) {
            try parse("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\nzz\r\n")
        }
    }

    @Test func lineSplitterKeepsPartialLines() {
        var splitter = LineSplitter()
        #expect(splitter.feed(Data("{\"a\":1}\n{\"b\"".utf8)).map { String(decoding: $0, as: UTF8.self) } == ["{\"a\":1}"])
        #expect(splitter.feed(Data(":2}\n".utf8)).map { String(decoding: $0, as: UTF8.self) } == ["{\"b\":2}"])
    }
}

@Suite("Logs")
struct LogTests {
    func frame(_ stream: UInt8, _ text: String) -> [UInt8] {
        let payload = Array(text.utf8)
        let size = UInt32(payload.count)
        return [stream, 0, 0, 0, UInt8(size >> 24), UInt8(size >> 16 & 0xFF), UInt8(size >> 8 & 0xFF), UInt8(size & 0xFF)] + payload
    }

    @Test func multiplexedFramesSplitAnywhere() {
        let bytes = frame(1, "2024-05-01T10:00:00.123456789Z hello\n")
            + frame(2, "2024-05-01T10:00:01.5Z oh no\n")
            + frame(1, "2024-05-01T10:00:02Z par")
            + frame(1, "tial\n")
        var demuxer = LogDemuxer(timestamps: true)
        var lines: [LogLine] = []
        for byte in bytes { lines += demuxer.feed(Data([byte])) }
        #expect(lines.map(\.text) == ["hello", "oh no", "partial"])
        #expect(lines.map(\.stream) == [.stdout, .stderr, .stdout])
        #expect(abs(lines[0].timestamp!.timeIntervalSince1970 - 1_714_557_600.123) < 0.001)
        #expect(abs(lines[1].timestamp!.timeIntervalSince1970 - 1_714_557_601.5) < 0.001)
        #expect(lines[2].timestamp == Date(timeIntervalSince1970: 1_714_557_602))
    }

    @Test func rawTTYOutputIsDetected() {
        var demuxer = LogDemuxer(timestamps: false)
        let lines = demuxer.feed(Data("plain tty output\r\nsecond".utf8)) + demuxer.flush()
        #expect(lines.map(\.text) == ["plain tty output", "second"])
    }

    @Test func shortRawOutputFlushes() {
        var demuxer = LogDemuxer(timestamps: false)
        #expect(demuxer.feed(Data("hi\n".utf8)).isEmpty)
        #expect(demuxer.flush().map(\.text) == ["hi"])
    }
}

@Suite("ANSI")
struct ANSITests {
    @Test func plainTextIsOneSpan() {
        #expect(ANSIParser.parse("hello") == [ANSISpan(text: "hello", style: ANSIStyle())])
    }

    @Test func colorsAndReset() {
        let spans = ANSIParser.parse("\u{1B}[1;31mERROR\u{1B}[0m done \u{1B}[38;5;208mx\u{1B}[38;2;1;2;3my")
        #expect(spans.map(\.text) == ["ERROR", " done ", "x", "y"])
        #expect(spans[0].style.bold)
        #expect(spans[0].style.foreground == .basic(1, bright: false))
        #expect(spans[1].style.isPlain)
        #expect(spans[2].style.foreground == .palette(208))
        #expect(spans[3].style.foreground == .rgb(1, 2, 3))
    }

    @Test func dropsNonColorSequences() {
        #expect(ANSIParser.strip("\u{1B}]0;title\u{07}a\u{1B}[2Kb\u{1B}[48;5;12mc") == "abc")
    }
}

@Suite("Models")
struct ModelTests {
    let json = """
    [{"Id":"aaa","Names":["/proj-db-1"],"Image":"postgres:18","ImageID":"sha256:1","Command":"docker-entrypoint.sh",
      "Created":1700000000,"State":"running","Status":"Up 2 days (healthy)",
      "Ports":[{"IP":"0.0.0.0","PrivatePort":5432,"PublicPort":5432,"Type":"tcp"},{"IP":"::","PrivatePort":5432,"PublicPort":5432,"Type":"tcp"},{"PrivatePort":9000,"Type":"tcp"}],
      "Labels":{"com.docker.compose.project":"proj","com.docker.compose.service":"db"},"Mounts":null},
     {"Id":"bbb","Names":["/loner"],"Image":"sha256:0123456789abcdef","State":"exited","Status":"Exited (1) 3 weeks ago","Labels":null},
     {"Id":"ccc","Names":["/proj-web-1"],"Image":"web","State":"exited","Status":"Exited (137) 1 hour ago",
      "Labels":{"com.docker.compose.project":"proj","com.docker.compose.service":"web"}}]
    """

    @Test func containersDecodeAndGroup() throws {
        let containers = try JSONDecoder().decode([ContainerSummary].self, from: Data(json.utf8))
        #expect(containers[0].displayName == "db")
        #expect(containers[0].health == .healthy)
        #expect(containers[0].publishedPorts.map(\.publicPort) == [5432])
        #expect(containers[1].shortImage == "0123456789ab")
        #expect(containers[0].shortImage == "postgres:18")
        #expect(containers[1].exitCode == 1)
        #expect(containers[1].exitedWithError)
        #expect(!containers[2].exitedWithError)

        let groups = ContainerGroup.make(from: containers)
        #expect(groups.map(\.title) == ["proj", "Standalone"])
        #expect(groups[0].containers.map(\.displayName) == ["db", "web"])
        #expect(groups[0].runningCount == 1)
    }

    @Test func imageReferences() {
        #expect(ImageSummary.split("localhost:5000/app:1.2") == ("localhost:5000/app", "1.2"))
        #expect(ImageSummary.split("localhost:5000/app") == ("localhost:5000/app", "latest"))
        #expect(ImageSummary.split(nil) == ("<none>", "<none>"))
    }

    @Test func statsMath() throws {
        let raw = """
        {"cpu_stats":{"cpu_usage":{"total_usage":2000000000},"system_cpu_usage":20000000000,"online_cpus":4},
         "precpu_stats":{"cpu_usage":{"total_usage":1000000000},"system_cpu_usage":10000000000,"online_cpus":4},
         "memory_stats":{"usage":300,"limit":1000,"stats":{"inactive_file":100}},
         "networks":{"eth0":{"rx_bytes":10,"tx_bytes":20},"eth1":{"rx_bytes":1,"tx_bytes":2}},
         "blkio_stats":{"io_service_bytes_recursive":[{"op":"read","value":7},{"op":"write","value":9}]},
         "pids_stats":{"current":12}}
        """
        let sample = StatsSample(raw: try JSONDecoder().decode(RawStats.self, from: Data(raw.utf8)))
        #expect(abs(sample.cpuPercent - 40) < 0.001)
        #expect(sample.memoryUsed == 200)
        #expect(sample.memoryFraction == 0.2)
        #expect(sample.networkRx == 11 && sample.networkTx == 22)
        #expect(sample.blockRead == 7 && sample.blockWrite == 9)
        #expect(sample.pids == 12)
    }

    @Test func dockerDates() {
        #expect(DockerDate.parse("0001-01-01T00:00:00Z") == nil)
        #expect(DockerDate.parse("2024-05-01T10:00:00Z") == Date(timeIntervalSince1970: 1_714_557_600))
    }
}

@Suite("Socket discovery")
struct LocatorTests {
    @Test func dockerHostWinsThenKnownPaths() {
        let home = URL(filePath: "/Users/someone")
        let list = SocketLocator.candidates(home: home, environment: ["DOCKER_HOST": "unix:///tmp/custom.sock"])
        #expect(list.first == DockerEndpoint(path: "/tmp/custom.sock", name: "Docker"))
        #expect(list.contains(DockerEndpoint(path: "/Users/someone/.colima/default/docker.sock", name: "Colima")))
        #expect(list.last?.path == "/var/run/docker.sock")
    }

    @Test func overrideIsExpanded() {
        let home = URL(filePath: "/Users/someone")
        let list = SocketLocator.endpoints(override: "~/.colima/work/docker.sock", home: home)
        #expect(list == [DockerEndpoint(path: "/Users/someone/.colima/work/docker.sock", name: "Colima")])
    }
}

/// Talks to the real engine. Run with `WHALER_LIVE=1 swift test`.
@Suite("Live engine", .enabled(if: ProcessInfo.processInfo.environment["WHALER_LIVE"] == "1"))
struct LiveTests {
    var client: DockerClient {
        get throws {
            let endpoint = try #require(SocketLocator.endpoints().first)
            return DockerClient(socketPath: endpoint.path)
        }
    }

    @Test func pingInfoAndLists() async throws {
        let client = try client
        try await client.ping()
        let info = try await client.info()
        #expect(info.ServerVersion != nil)
        let containers = try await client.containers()
        _ = try await client.images()
        _ = try await client.volumes()
        print("engine \(info.ServerVersion ?? "?"), \(containers.count) containers")
    }

    @Test func streamsStatsAndLogs() async throws {
        let client = try client
        guard let running = try await client.containers().first(where: { $0.state == .running }) else { return }
        var samples = 0
        for try await sample in client.stats(running.id) {
            samples += 1
            print("stats", running.name, sample.cpuPercent, sample.memoryUsed)
            if samples == 2 { break }
        }
        #expect(samples == 2)

        var lines: [LogLine] = []
        for try await batch in client.logs(running.id, tail: 5, follow: false) { lines += batch }
        print("logs", lines.count, lines.last?.text.prefix(80) ?? "")
        #expect(lines.count <= 5)
    }

    @Test func apiErrorsCarryDockersMessage() async throws {
        let client = try client
        await #expect(throws: DockerError.self) { try await client.inspect("no-such-container-whaler") }
    }
}

@Suite("Container age")
struct AgeTests {
    private func container(_ state: String, _ status: String) throws -> ContainerSummary {
        let json = #"{"Id":"x","Names":["/x"],"Image":"i","State":"\#(state)","Status":"\#(status)"}"#
        return try JSONDecoder().decode(ContainerSummary.self, from: Data(json.utf8))
    }

    @Test(arguments: [
        ("running", "Up 2 hours (healthy)", "2h"),
        ("running", "Up About an hour", "1h"),
        ("running", "Up Less than a second", "now"),
        ("running", "Up 14 minutes (health: starting)", "14m"),
        ("paused", "Up 3 days (Paused)", "3d"),
        ("exited", "Exited (0) 3 weeks ago", "3w ago"),
        ("exited", "Exited (137) 40 seconds ago", "40s ago"),
        ("restarting", "Restarting (1) 8 seconds ago", "8s ago"),
        ("created", "Created", nil),
    ])
    func compacts(state: String, status: String, expected: String?) throws {
        #expect(try container(state, status).age == expected)
    }

    @Test func severityOrdersWorstFirst() throws {
        #expect(try container("exited", "Exited (1) 1 minute ago").severity > container("running", "Up 1 minute (unhealthy)").severity)
        #expect(try container("running", "Up 1 minute (unhealthy)").severity > container("running", "Up 1 minute").severity)
        #expect(try container("exited", "Exited (0) 1 minute ago").severity == 0)
    }
}
