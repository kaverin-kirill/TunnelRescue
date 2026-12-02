#!/usr/bin/env python3
"""Exercise actual chain methods, especially shared busy state between hops."""
from pathlib import Path
import subprocess,tempfile
root=Path(__file__).resolve().parent.parent
source=(root/'WireTunnels/Services/TunnelManager.swift').read_text()
a=source.index('    func isHopChainBusy(');b=source.index('    /// The enabled chain',a);busy=source[a:b]
a=source.index('    func connectHopChain(');b=source.index('    /// Re-derives the chain',a);methods=source[a:b]
f=(root/'Tests/RecoveryLifecycleTests.swift').read_text();f=f[:f.index('@main struct RecoveryLifecycleTests')]
f=f.replace('private struct RouteEntry {}','private struct RouteEntry {}\nprivate typealias HopChain = TestChain\nprivate struct Recovery { func cancel(_ id: UUID) {} }')
f=f.replace('    var configPath = "Test.conf"','    var configPath = "Test.conf"\n    var name: String { configPath }')
f=f.replace('    var failGuard = false','    var onRoutes: (() -> Void)?\n    var failGuard = false')
f=f.replace('events.append(entries.isEmpty ? "clear-chain-route" : "restore-chain-route")','events.append(entries.isEmpty ? "clear-chain-route" : "restore-chain-route"); onRoutes?()')
f=f.replace('@MainActor private final class Fixture {','''@MainActor private final class Fixture {
    let recovery = Recovery()
    var disconnectingTunnels: Set<UUID> = []
    var errorMessage: String?
    var connectionUnavailableReason: String? = "Not ready"
    func connectTunnel(_ tunnel: TestTunnel, suppressSystemDNS: Bool = false) async {
        commandService.events.append("connect:" + tunnel.configPath + (suppressSystemDNS ? ":without-dns" : ""))
        let i = tunnels.firstIndex { $0.id == tunnel.id }!; tunnels[i].isActive = true; tunnels[i].interfaceName = "utun40"
    }
    @discardableResult func disconnectTunnel(_ tunnel: TestTunnel) async -> Bool {
        commandService.events.append("disconnect:" + tunnel.configPath)
        let i = tunnels.firstIndex { $0.id == tunnel.id }!; tunnels[i].isActive = false
        return true
    }
''')
f=f.replace('connectingTunnels.contains(id) }','connectingTunnels.contains(id) || disconnectingTunnels.contains(id) }')
a=f.index('    func run() async -> Bool');b=f.index('    // INSERT_REAL_RECOVERY_METHOD',a)
f=f[:a]+f[b:];f=f.replace('    // INSERT_REAL_RECOVERY_METHOD',busy+methods)
f+='''
@main struct HopChainTests {
 @MainActor static func main() async {
  let good = Fixture(chain: true); good.tunnels[0].isActive = false; good.tunnels[1].isActive = false
  let chain = good.chain!
  good.commandService.onRoutes = {
   precondition(good.isHopChainBusy(chain), "The menu must stay disabled between hop operations")
   precondition(good.connectingTunnels.isEmpty && good.disconnectingTunnels.isEmpty)
  }
  await good.connectHopChain(chain)
  precondition(good.tunnels.allSatisfy { $0.isActive } && !good.isHopChainBusy(chain))
  precondition(good.commandService.events == ["connect:Hop.conf:without-dns", "restore-chain-route", "connect:Exit.conf"])
  good.commandService.events = []
  let stopped = await good.disconnectHopChain(chain)
  precondition(stopped && good.tunnels.allSatisfy { !$0.isActive } && !good.isHopChainBusy(chain))
  precondition(good.commandService.events == ["disconnect:Exit.conf", "clear-chain-route", "disconnect:Hop.conf"])

  let partial = Fixture(chain: true); partial.tunnels[1].isActive = false
  let partialStop = await partial.disconnectHopChain(partial.chain!)
  precondition(partialStop && partial.tunnels.allSatisfy { !$0.isActive })
  precondition(partial.commandService.events == ["clear-chain-route", "disconnect:Hop.conf"])

  for operation in 0..<3 {
   let blocked = Fixture(chain: true); blocked.tunnels[0].isActive = false; blocked.tunnels[1].isActive = false
   let c = blocked.chain!
   if operation == 0 { blocked.connectingChains.insert(c.id) }
   if operation == 1 { blocked.connectingTunnels.insert(c.hopTunnelID) }
   if operation == 2 { blocked.disconnectingTunnels.insert(c.exitTunnelID) }
   precondition(blocked.isHopChainBusy(c))
   await blocked.connectHopChain(c)
   let blockedStop = await blocked.disconnectHopChain(c)
   precondition(!blockedStop && blocked.commandService.events.isEmpty)
  }
  print("PASS: actual chain operations retain shared busy state between hops, preserve start/stop order, clean up partial chains, and reject overlapping operations")
 }
}
'''
with tempfile.TemporaryDirectory() as d:
 p=Path(d)/'Test.swift';p.write_text(f)
 exe=Path(d)/'test'
 subprocess.run(['swiftc',str(root/'Shared/KillSwitchEntry.swift'),str(p),'-o',str(exe)],check=True)
 subprocess.run([str(exe)],check=True)
