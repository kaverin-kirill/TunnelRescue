import Foundation
import Combine
import Darwin

nonisolated struct RecoverySettings: Codable, Equatable {
    var enabled = true
    var intervalSeconds = 15
    var failureLimit = 3
    var targets: [String: String] = [:]

    var validationMessage: String? {
        guard [15, 30, 60].contains(intervalSeconds), (2...10).contains(failureLimit) else {
            return "Choose a listed interval and between 2 and 10 failed checks."
        }
        for value in targets.values where !value.trimmingCharacters(in: .whitespaces).isEmpty {
            guard !value.contains("/"), (try? IPPrefix.inventoryPrefixes([value.trimmingCharacters(in: .whitespaces)])) != nil else {
                return "Probe targets must be IPv4 or IPv6 addresses, without a prefix or hostname."
            }
        }
        return nil
    }
}

nonisolated enum RecoveryProbe: Equatable {
    case https(host: String, ip: String, path: String)
    case ping(String)
}

nonisolated struct RecoverySnapshot {
    let id: UUID
    let name: String
    let members: Set<UUID>
    let active: Bool
    let busy: Bool
    let interface: String?
    let received: Int64
    let addresses: [String]
    let allowed: [String]
    let excluded: [String]
    let dns: [String]

    func probes(override: String?) -> [RecoveryProbe] {
        let prefixes = allowed.compactMap { try? IPPrefix($0) }
        let exclusions = excluded.compactMap { try? IPPrefix($0) }
        let local = addresses.compactMap { try? IPPrefix(String($0.split(separator: "/")[0])) }
        func routed(_ ip: String) -> Bool {
            guard (try? IPPrefix.inventoryPrefixes([ip])) != nil,
                  let address = try? IPPrefix(ip), !local.contains(address) else { return false }
            return prefixes.contains { $0.contains(address) } && !exclusions.contains { $0.contains(address) }
        }
        if let custom = override?.trimmingCharacters(in: .whitespaces), !custom.isEmpty {
            return routed(custom) ? [.ping(custom)] : []
        }
        var probes: [RecoveryProbe] = []
        if routed("1.1.1.1") { probes.append(.https(host: "one.one.one.one", ip: "1.1.1.1", path: "/cdn-cgi/trace")) }
        if routed("8.8.8.8") { probes.append(.https(host: "dns.google", ip: "8.8.8.8", path: "/resolve?name=example.com&type=A")) }
        if probes.isEmpty, addresses.contains(where: { $0.contains(":") }) {
            if routed("2606:4700:4700::1111") { probes.append(.https(host: "one.one.one.one", ip: "2606:4700:4700::1111", path: "/cdn-cgi/trace")) }
            if routed("2001:4860:4860::8888") { probes.append(.https(host: "dns.google", ip: "2001:4860:4860::8888", path: "/resolve?name=example.com&type=A")) }
        }
        if !probes.isEmpty { return probes }
        return dns.filter(routed).prefix(2).map { .ping($0) }
    }
}

@MainActor
final class AutomaticRecovery: ObservableObject {
    @Published private(set) var settings: RecoverySettings
    @Published private(set) var status: [UUID: String] = [:]
    private struct State {
        var members: Set<UUID>
        var interface: String?
        var graceUntil: TimeInterval
        var failures = 0
        var attempts = 0
        var nextRetry: TimeInterval = 0
        var pending = false
        var received: Int64
    }
    private var states: [UUID: State] = [:]
    private var epochs: [UUID: Int] = [:]
    private var revision = 0
    private var passing = false
    private var task: Task<Void, Never>?
    private var snapshots: () -> [RecoverySnapshot] = { [] }
    private var restart: (UUID, @escaping @MainActor () -> Bool) async -> Bool = { _, _ in false }
    private let defaults: UserDefaults
    private let schedulesAutomatically: Bool
    var clock: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    var probe: (String, [RecoveryProbe]) async -> Bool = { interface, probes in
        await Task.detached { RecoveryProbeRunner.check(interface: interface, probes: probes) }.value
    }
    var report: (String) -> Void = { _ in }

    init(defaults: UserDefaults = .standard, schedulesAutomatically: Bool = true) {
        self.defaults = defaults
        self.schedulesAutomatically = schedulesAutomatically
        if let data = defaults.data(forKey: "recovery.settings"),
           let saved = try? JSONDecoder().decode(RecoverySettings.self, from: data), saved.validationMessage == nil {
            settings = saved
        } else { settings = RecoverySettings() }
    }

    func attach(snapshots: @escaping () -> [RecoverySnapshot],
                restart: @escaping (UUID, @escaping @MainActor () -> Bool) async -> Bool) {
        self.snapshots = snapshots
        self.restart = restart
        start()
    }

    @discardableResult
    func apply(_ settings: RecoverySettings) -> String? {
        if let message = settings.validationMessage { return message }
        self.settings = settings
        defaults.set(try? JSONEncoder().encode(settings), forKey: "recovery.settings")
        revision += 1
        states = [:]
        status = [:]
        start()
        return nil
    }

    func cancel(_ id: UUID) {
        let ids = Set(states.filter { $0.key == id || $0.value.members.contains(id) }.map(\.key)).union([id])
        for key in ids {
            epochs[key, default: 0] += 1
            states.removeValue(forKey: key)
            status.removeValue(forKey: key)
        }
    }

    func stop() {
        revision += 1
        task?.cancel()
        task = nil
    }

    private func start() {
        task?.cancel()
        guard settings.enabled, schedulesAutomatically else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.pass()
                try? await Task.sleep(for: .seconds(self.settings.intervalSeconds))
            }
        }
    }

    /// One pass is injectable and deterministic in tests; concurrent passes never overlap.
    func pass() async {
        guard settings.enabled, !passing else { return }
        passing = true
        defer { passing = false }
        let current = snapshots()
        let liveIDs = Set(current.map(\.id))
        states = states.filter { liveIDs.contains($0.key) }
        status = status.filter { liveIDs.contains($0.key) }
        for snapshot in current {
            let id = snapshot.id, epoch = epochs[snapshot.id, default: 0], version = revision
            let valid: @MainActor () -> Bool = { [weak self] in
                guard let self else { return false }
                return self.settings.enabled && self.revision == version && self.epochs[id, default: 0] == epoch
            }
            if snapshot.busy { status[id] = "Waiting for the current operation"; continue }
            guard snapshot.active || states[id]?.pending == true else {
                states.removeValue(forKey: id); status[id] = "Disconnected"; continue
            }
            var state = states[id] ?? State(members: snapshot.members, interface: snapshot.interface,
                                           graceUntil: clock() + 30, received: snapshot.received)
            if state.interface != snapshot.interface, snapshot.active {
                state.interface = snapshot.interface
                state.graceUntil = clock() + 30
                state.failures = 0
            }
            let probes = snapshot.probes(override: settings.targets[id.uuidString])
            guard !probes.isEmpty else {
                status[id] = "Choose a reachable probe IP for this tunnel"
                states[id] = state
                continue
            }
            var answered = false
            if snapshot.active, let interface = snapshot.interface {
                answered = await probe(interface, probes)
                guard valid(), !Task.isCancelled else { continue }
            }
            if answered {
                state.failures = 0; state.attempts = 0; state.pending = false
                status[id] = "Healthy — probe answered through the tunnel"
            } else if !state.pending && snapshot.active && snapshot.received - state.received >= 1024 {
                state.failures = 0; state.pending = false
                status[id] = "Receiving traffic; probe did not answer"
            } else if clock() < state.graceUntil {
                status[id] = "Waiting for the connection to settle"
            } else {
                state.failures += 1
                status[id] = "No reply (\(state.failures)/\(settings.failureLimit))"
                if state.failures >= settings.failureLimit || state.pending {
                    if clock() < state.nextRetry {
                        status[id] = "Waiting \(Int(ceil(state.nextRetry - clock()))) s before another recovery"
                    } else {
                        state.pending = true
                        state.attempts += 1
                        states[id] = state
                        status[id] = "Recovering — firewall protection stays armed"
                        report("Automatic recovery: restarting \(snapshot.name) after repeated unanswered probes")
                        let started = await restart(id, valid)
                        guard valid(), !Task.isCancelled else { continue }
                        state.nextRetry = clock() + min(600, 60 * pow(2, Double(min(state.attempts - 1, 4))))
                        state.graceUntil = clock() + 30
                        state.failures = 0
                        status[id] = started ? "Restarted; waiting for a protected probe reply" : "Recovery not confirmed; retry scheduled — see Log"
                    }
                }
            }
            state.received = snapshot.received
            states[id] = state
        }
    }
}

nonisolated enum RecoveryProbeRunner {
    static func check(interface: String, probes: [RecoveryProbe]) -> Bool {
        guard interface.range(of: "^utun[0-9]+$", options: .regularExpression) != nil else { return false }
        for probe in probes {
            switch probe {
            case .ping(let ip):
                if echo(ip: ip, interface: interface) { return true }
            case .https(let host, let ip, let path):
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
                let resolved = ip.contains(":") ? "[\(ip)]" : ip
                process.arguments = ["-q", "--noproxy", "*", "--interface", "if!\(interface)",
                                     ip.contains(":") ? "--ipv6" : "--ipv4", "--resolve", "\(host):443:\(resolved)",
                                     "--connect-timeout", "3", "--max-time", "4", "--silent", "--fail",
                                     "--output", "/dev/null", "https://\(host)\(path)"]
                process.standardOutput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice
                do { try process.run(); process.waitUntilExit(); if process.terminationStatus == 0 { return true } }
                catch { continue }
            }
        }
        return false
    }

    /// Darwin's IPV6_BOUND_IF is required: ping6's -I only selects a source
    /// address for some destinations and is not a general route binding.
    private static func echo(ip: String, interface: String) -> Bool {
        let ipv6 = ip.contains(":")
        let family = ipv6 ? AF_INET6 : AF_INET
        let fd = socket(family, SOCK_DGRAM, ipv6 ? IPPROTO_ICMPV6 : IPPROTO_ICMP)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var index = if_nametoindex(interface)
        guard index != 0, setsockopt(fd, ipv6 ? IPPROTO_IPV6 : IPPROTO_IP,
                                    ipv6 ? IPV6_BOUND_IF : IP_BOUND_IF,
                                    &index, socklen_t(MemoryLayout.size(ofValue: index))) == 0 else { return false }
        var timeout = timeval(tv_sec: 2, tv_usec: 0)
        guard setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout.size(ofValue: timeout))) == 0 else { return false }
        let nonce = Data(UUID().uuidString.utf8)
        var packet = [UInt8](repeating: 0, count: 8) + Array(nonce)
        packet[0] = ipv6 ? 128 : 8
        packet[7] = 1
        if !ipv6 {
            var sum: UInt32 = 0
            for offset in stride(from: 0, to: packet.count, by: 2) {
                sum += UInt32(packet[offset]) << 8
                if offset + 1 < packet.count { sum += UInt32(packet[offset + 1]) }
            }
            while sum >> 16 != 0 { sum = (sum & 0xffff) + (sum >> 16) }
            let checksum = ~UInt16(sum)
            packet[2] = UInt8(checksum >> 8); packet[3] = UInt8(checksum & 0xff)
        }
        let sent: Int
        if ipv6 {
            var address = sockaddr_in6()
            address.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
            address.sin6_family = sa_family_t(AF_INET6)
            guard inet_pton(AF_INET6, ip, &address.sin6_addr) == 1 else { return false }
            sent = withUnsafePointer(to: &address) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    sendto(fd, packet, packet.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in6>.size))
                }
            }
        } else {
            var address = sockaddr_in()
            address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            address.sin_family = sa_family_t(AF_INET)
            guard inet_pton(AF_INET, ip, &address.sin_addr) == 1 else { return false }
            sent = withUnsafePointer(to: &address) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    sendto(fd, packet, packet.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
        guard sent == packet.count else { return false }
        var reply = [UInt8](repeating: 0, count: 2048)
        let count = recv(fd, &reply, reply.count, 0)
        guard count > 0 else { return false }
        return isEchoReply(Data(reply.prefix(count)), nonce: nonce, ipv6: ipv6)
    }

    static func isEchoReply(_ data: Data, nonce: Data, ipv6: Bool) -> Bool {
        let bytes = Array(data)
        guard let first = bytes.first else { return false }
        let offset = first >> 4 == 4 ? Int(first & 15) * 4 : (first >> 4 == 6 ? 40 : 0)
        guard bytes.count >= offset + 8, bytes[offset] == (ipv6 ? 129 : 0), bytes[offset + 1] == 0 else { return false }
        return Data(bytes.dropFirst(offset + 8)) == nonce
    }
}
