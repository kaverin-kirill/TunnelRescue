import Foundation

nonisolated struct KillSwitchEntry: Codable {
    let interfaceName: String
    let endpointHost: String
    let endpointPort: Int
    var allowInterface: Bool? = nil
    var transportInterfaceName: String? = nil
    var listenPort: Int? = nil

    static func rules(for entries: [Self], localRules: [String] = []) -> String {
        var lines = ["pass quick on lo0 all keep state (if-bound)"]
        for entry in entries {
            if let transport = entry.transportInterfaceName {
                let source = entry.listenPort.map { " from any port \($0)" } ?? ""
                lines.append("block drop out quick on ! \(transport) proto udp\(source) to \(entry.endpointHost) port \(entry.endpointPort) user root")
            }
        }
        for entry in entries {
            if entry.allowInterface != false {
                lines.append("pass quick on \(entry.interfaceName) all keep state (if-bound)")
            }
            let transport = entry.transportInterfaceName.map { " on \($0)" } ?? ""
            let source = entry.listenPort.map { " from any port \($0)" } ?? ""
            lines.append("pass out quick\(transport) proto udp\(source) to \(entry.endpointHost) port \(entry.endpointPort) user root keep state (if-bound)")
        }
        lines += localRules
        // A final quick deny must terminate parent-anchor evaluation too: macOS
        // Internet Sharing installs a later, unrestricted pass on the uplink.
        lines.append("block drop quick all")
        return lines.joined(separator: "\n") + "\n"
    }
}

/// Derived by the privileged helper from the OS, never from client-supplied PF text.
/// VM bridges need an ingress/egress allowance; their forwarded WAN packets still
/// encounter the physical uplink's final deny. Physical bridges are never trusted.
nonisolated enum KillSwitchLocalNetwork {
    static func rules(ifconfig: String, allowLAN: Bool = true) -> [String] {
        var sections: [(String, [String])] = []
        for line in ifconfig.components(separatedBy: .newlines) {
            if !line.hasPrefix("\t"), !line.hasPrefix(" "), let colon = line.firstIndex(of: ":") {
                let name = String(line[..<colon])
                sections.append((name, []))
            } else if !sections.isEmpty { sections[sections.count - 1].1.append(line.trimmingCharacters(in: .whitespaces)) }
        }
        func numbered(_ name: String, _ prefix: String) -> Bool {
            name.hasPrefix(prefix) && !name.dropFirst(prefix.count).isEmpty && name.dropFirst(prefix.count).allSatisfy(\.isNumber)
        }
        var rules: [String] = []
        for (name, lines) in sections {
            if numbered(name, "bridge") {
                let members = lines.filter { $0.hasPrefix("member:") }.compactMap { $0.split(separator: " ").dropFirst().first.map(String.init) }
                if !members.isEmpty && members.allSatisfy({ numbered($0, "vmenet") }) {
                    rules.append("pass quick on \(name) all keep state (if-bound)")
                }
            }
            guard numbered(name, "en") else { continue }
            // Link setup is necessary before the VPN can reconnect. No general
            // IPv6 or DNS exception is granted on the physical network.
            rules.append("pass out quick on \(name) inet proto udp from any port 68 to any port 67 keep state (if-bound)")
            rules.append("pass in quick on \(name) inet proto udp from any port 67 to any port 68 keep state (if-bound)")
            rules.append("pass quick on \(name) inet6 proto ipv6-icmp icmp6-type { 133, 134, 135, 136 } keep state (if-bound)")
            guard allowLAN else { continue }
            for line in lines where line.hasPrefix("inet ") {
                let parts = line.split(separator: " ").map(String.init)
                guard parts.count >= 4, parts[2] == "netmask", let mask = UInt32(parts[3].replacingOccurrences(of: "0x", with: ""), radix: 16) else { continue }
                let octets = parts[1].split(separator: ".").compactMap { UInt8($0) }
                guard octets.count == 4 else { continue }
                let ip = octets.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
                let prefix = mask.nonzeroBitCount
                guard prefix > 0, mask == UInt32.max << (32 - prefix) else { continue }
                let network = ip & mask
                // Require the entire connected subnet to fit a private range;
                // an unusual/hostile netmask must not open public destinations.
                let privateRanges: [(UInt32, Int)] = [(0x0a000000, 8), (0xac100000, 12), (0xc0a80000, 16), (0xa9fe0000, 16)]
                guard privateRanges.contains(where: { base, bits in prefix >= bits && network >> (32 - bits) == base >> (32 - bits) }) else { continue }
                let cidr = "\((network >> 24) & 255).\((network >> 16) & 255).\((network >> 8) & 255).\(network & 255)/\(prefix)"
                rules.append("pass quick on \(name) inet from \(cidr) to \(cidr) keep state (if-bound)")
            }
        }
        return rules
    }
}
