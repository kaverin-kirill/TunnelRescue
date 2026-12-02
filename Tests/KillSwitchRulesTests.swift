import Foundation

@main
struct KillSwitchRulesTests {
    static func main() {
        let rules = KillSwitchEntry.rules(for: [
            KillSwitchEntry(interfaceName: "utun4", endpointHost: "198.51.100.7", endpointPort: 51820),
            KillSwitchEntry(interfaceName: "utun5", endpointHost: "2001:db8::7", endpointPort: 443)
        ]).split(separator: "\n").map(String.init)
        guard rules.first == "pass quick on lo0 all keep state (if-bound)" && rules.last == "block drop quick all" else {
            print("FAIL: the kill switch must start by blocking everything except loopback"); exit(1)
        }
        guard rules.contains("pass quick on utun4 all keep state (if-bound)"), rules.contains("pass quick on utun5 all keep state (if-bound)") else {
            print("FAIL: every armed tunnel interface must pass"); exit(1)
        }
        let endpoints = rules.filter { $0.hasPrefix("pass out quick proto udp") }
        guard endpoints.count == 2, endpoints.allSatisfy({ $0.hasSuffix("user root keep state (if-bound)") }) else {
            print("FAIL: the endpoint exception must be limited to root-owned WireGuard transport"); exit(1)
        }
        // After "block drop all" a stateless exception would drop the server's replies.
        guard !rules.contains(where: { $0.contains("no state") }) else {
            print("FAIL: kill switch rules must keep state so the server's replies are accepted"); exit(1)
        }
        guard KillSwitchEntry.rules(for: []) == "pass quick on lo0 all keep state (if-bound)\nblock drop quick all\n" else {
            print("FAIL: an empty entry list must still block"); exit(1)
        }
        let held = KillSwitchEntry.rules(for: [KillSwitchEntry(interfaceName: "utun4", endpointHost: "198.51.100.7", endpointPort: 51820, allowInterface: false, listenPort: 40000)])
        precondition(!held.contains("pass quick on utun4"), "A held recovery guard must not allow a stale interface")
        precondition(held.contains("from any port 40000"), "Only the tunnel's own UDP port is allowed")
        let chain = KillSwitchEntry.rules(for: [KillSwitchEntry(interfaceName: "utun5", endpointHost: "198.51.100.7", endpointPort: 51820, allowInterface: true, transportInterfaceName: "utun4", listenPort: 40001)])
        precondition(chain.contains("block drop out quick on ! utun4 proto udp from any port 40001"))
        precondition(chain.contains("pass out quick on utun4 proto udp from any port 40001"))
        let topology = """
        en0: flags=8863
        \tinet 192.168.1.17 netmask 0xffffff00 broadcast 192.168.1.255
        bridge100: flags=8863
        \tmember: vmenet0 flags=3
        bridge0: flags=8822
        \tmember: en1 flags=3
        bridge2: flags=8863
        \tmember: vmenet1 flags=3
        \tmember: en2 flags=3
        bridge3: flags=8863
        """
        let local = KillSwitchLocalNetwork.rules(ifconfig: topology, allowLAN: false)
        precondition(local.contains("pass quick on bridge100 all keep state (if-bound)"))
        precondition(!local.contains { $0.contains("on bridge0 ") || $0.contains("on bridge2 ") || $0.contains("on bridge3 ") })
        precondition(!local.contains { $0.contains("192.168.") }, "Wi-Fi peers must not reach published Docker services")
        precondition(local.allSatisfy { $0.contains("keep state (if-bound)") })
        let withDocker = KillSwitchEntry.rules(for: [], localRules: local)
        precondition(withDocker.hasSuffix("block drop quick all\n"), "Later Sharing passes must be unreachable")
        let parser = Process(); parser.executableURL = URL(fileURLWithPath: "/sbin/pfctl")
        parser.arguments = ["-a", "com.apple/tunnelrescue.killswitch", "-n", "-f", "-"]
        let input = Pipe(); parser.standardInput = input
        parser.standardOutput = FileHandle.nullDevice; parser.standardError = FileHandle.nullDevice
        try! parser.run(); input.fileHandleForWriting.write(Data((chain + withDocker).utf8)); try! input.fileHandleForWriting.close(); parser.waitUntilExit()
        precondition(parser.terminationStatus == 0, "Darwin PF must accept chain protection rules")
        print("PASS: kill switch rules block by default, pass the tunnel and keep state for the endpoint")
    }
}
