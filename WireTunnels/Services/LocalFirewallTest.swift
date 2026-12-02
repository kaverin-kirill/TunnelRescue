import Foundation

/// Opt-in local integration harness. It never grants helper access or changes
/// recovery preferences, and runs only with the explicit diagnostic CLI flag.
@MainActor final class LocalFirewallTest {
    enum Failure: Error, LocalizedError {
        case invalidSetup, controllerTimeout, recoveryFailed, disconnectFailed
        case quitFailed, journalFailed, unexpectedConnectivity(String)
        var errorDescription: String? { String(describing: self) }
    }
    let directory: URL
    private var events: [[String: String]] = []
    init(directory: URL) { self.directory = directory }
    func record(_ phase: String, message: String? = nil) throws {
        events.append(["phase": phase, "message": message ?? "", "time": ISO8601DateFormatter().string(from: Date())])
        let data = try JSONSerialization.data(withJSONObject: ["phase": phase, "events": events], options: .prettyPrinted)
        try data.write(to: directory.appendingPathComponent("app-result.json"), options: .atomic)
    }
    nonisolated private static func command(_ executable: String, _ arguments: [String]) -> (Int32, String) {
        let process = Process(); process.executableURL = URL(fileURLWithPath: executable); process.arguments = arguments
        let pipe = Pipe(); process.standardOutput = pipe; process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile(); process.waitUntilExit()
            return (process.terminationStatus, String(decoding: data, as: UTF8.self))
        } catch { return (-1, "") }
    }
    func expectInternet(available: Bool, interface: String?, attempts: Int = 10) async throws {
        let arguments = ["-q", "--noproxy", "*", "--ipv4", "--resolve", "one.one.one.one:443:1.1.1.1", "--connect-timeout", "1", "--max-time", "2", "--silent", "--fail", "https://one.one.one.one/cdn-cgi/trace"]
        let hostArguments = arguments + (interface.map { ["--interface", "if!" + $0] } ?? [])
        // Healthy checks retry briefly for the new WireGuard handshake. Offline
        // checks are single attempts and must fail from both the host and Docker.
        for attempt in 0..<(available ? max(1, attempts) : 1) {
            let result = await Task.detached {
                let host = Self.command("/usr/bin/curl", hostArguments)
                let docker = Self.command("/usr/local/bin/docker", ["exec", "tunnelrescue-firewall-probe", "curl"] + arguments)
                let local = Self.command("/usr/bin/curl", ["-q", "--noproxy", "*", "--max-time", "2", "--silent", "--output", "/dev/null", "--write-out", "%{http_code}", "http://127.0.0.1:18080/"])
                return (host, docker, local)
            }.value
            let hostOK = result.0.0 == 0, dockerOK = result.1.0 == 0
            let localOK = result.2.0 == 0 && result.2.1 == "200"
            let exitIP: (String) -> String? = { $0.split(separator: "\n").first { $0.hasPrefix("ip=") }.map(String.init) }
            let sameExit = !available || (exitIP(result.0.1) != nil && exitIP(result.0.1) == exitIP(result.1.1))
            if hostOK == available && dockerOK == available && localOK && sameExit { return }
            if !available || attempt == max(1, attempts) - 1 { throw Failure.unexpectedConnectivity("host=\(result.0.0), docker=\(result.1.0), local=\(result.2.1)") }
            try await Task.sleep(for: .seconds(1))
        }
    }
}
