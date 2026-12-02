#!/usr/bin/env python3
"""Compile public reconnect APIs and their real protected implementation."""
from pathlib import Path
import subprocess,tempfile
root=Path(__file__).resolve().parent.parent
s=(root/'WireTunnels/Services/TunnelManager.swift').read_text()
a=s.index('    func canReconnectTunnel(');b=s.index('    /// Explicit local diagnostic',a);public=s[a:b]
a=s.index('    private func recoverStalledConnection(');b=s.index('    /// Lowercases and strips',a);protected=s[a:b]
a=s.index('    func isHopChainBusy(');b=s.index('    /// The enabled chain',a);busy=s[a:b]
f=(root/'Tests/RecoveryLifecycleTests.swift').read_text();f=f[:f.index('@main struct RecoveryLifecycleTests')]
f=f.replace('private struct RouteEntry {}','''private struct RouteEntry {}
private typealias Tunnel = TestTunnel
private typealias HopChain = TestChain
private enum AppPaths { static let runtimeConfigDir = URL(fileURLWithPath: "/test-runtime") }
private struct Feedback {
 func begin(_ id: UUID, reconnecting: Bool) {}
 func finish(_ id: UUID) {}
 func completeConnection(_ id: UUID, isActive: Bool) {}
}
private class Network { var connected: Set<UUID> = []; func userDidConnect(_ id: UUID) { connected.insert(id) } }
private class Recovery { var cancelled: Set<UUID> = []; func cancel(_ id: UUID) { cancelled.insert(id) } }
''')
f=f.replace('    var configPath = "Test.conf"','''    var configPath = "Test.conf"
    var name: String { configPath }
    var isKillSwitchEnabled = true
    var connectedAt: Date? = nil''')
f=f.replace('@MainActor private final class Fixture {','''@MainActor private final class Fixture {
    let recovery = Recovery()
    let networkMonitor = Network()
    var connectionFeedback = Feedback()
    var errorMessage: String?
    func savePersonalTunnelsOnly() {}
    func chain(containing id: UUID) -> TestChain? { chain }
    func disarmKillSwitch(for tunnel: TestTunnel) async {
        killSwitchArmedTunnelIDs.remove(tunnel.id); killSwitchLastKnownEntry.removeValue(forKey: tunnel.id)
        try! await commandService.syncKillSwitch(entries: Array(killSwitchLastKnownEntry.values))
    }
''')
f=f.replace('        if chain { self.chain =','        for i in tunnels.indices { tunnels[i].runtimeConfigPath = tunnels[i].configPath }\n        if chain { self.chain =',1)
a=f.index('    func run() async -> Bool');b=f.index('    private func persistKillSwitchGuard()',a);f=f[:a]+f[b:]
f=f.replace('    // INSERT_REAL_RECOVERY_METHOD',public+busy+protected)
f+='''
@main struct ManualReconnectTests {
 @MainActor static func main() async {
  let good = Fixture();let id = good.tunnels[0].id
  let success = await good.reconnectTunnel(good.tunnels[0])
  precondition(success && good.killSwitchArmedTunnelIDs.contains(id))
  precondition(good.commandService.events.first == "guard")
  precondition(good.commandService.guards.first!.allSatisfy { $0.allowInterface == false })
  precondition(good.tunnels[0].connectedAt != nil && good.networkMonitor.connected.contains(id))

  let blocked = Fixture();blocked.commandService.failGuard = true
  let blockResult = await blocked.reconnectTunnel(blocked.tunnels[0])
  precondition(!blockResult && !blocked.commandService.events.contains { $0.hasPrefix("stop:") })
  let failed = Fixture();failed.tunnels[0].isKillSwitchEnabled = false;failed.commandService.failStart = true
  let failResult = await failed.reconnectTunnel(failed.tunnels[0])
  precondition(!failResult && !failed.killSwitchArmedTunnelIDs.isEmpty)
  precondition(failed.commandService.guards.last!.allSatisfy { $0.allowInterface == false })

  let off = Fixture();off.tunnels[0].isKillSwitchEnabled = false
  let offResult = await off.reconnectTunnel(off.tunnels[0])
  precondition(offResult && off.killSwitchArmedTunnelIDs.isEmpty)
  precondition(off.commandService.guards.dropLast().allSatisfy { !$0.isEmpty }, "Only successful completion may release a temporary guard")

  let chained = Fixture(chain: true)
  let chainResult = await chained.reconnectTunnel(chained.tunnels[0])
  precondition(chainResult)
  let events = chained.commandService.events
  precondition(events.firstIndex(of:"stop:Exit.conf")! < events.firstIndex(of:"stop:Hop.conf")!)
  precondition(events.firstIndex(of:"start:Hop.conf")! < events.firstIndex(of:"start:Exit.conf")!)
  precondition(chained.recovery.cancelled == Set(chained.tunnels.map(\\.id)))

  let stopped = Fixture();stopped.tunnels[0].isActive = false
  let stopResult = await stopped.reconnectTunnel(stopped.tunnels[0])
  precondition(!stopResult && stopped.commandService.events.isEmpty)
  let managed = Fixture();managed.currentUserIsAdministrator = false
  managed.tunnels[0].scope = .managed;managed.tunnels[0].managedPolicy = Policy(usersCanConnect:true,usersCanDisconnect:false)
  let managedResult = await managed.reconnectTunnel(managed.tunnels[0])
  precondition(!managedResult && managed.commandService.events.isEmpty)
  print("PASS: manual reconnect arms protection before stop, aborts on guard failure, retains failed guards, restores disabled policy only on success, resets time, and reconnects whole chains")
 }
}
'''
with tempfile.TemporaryDirectory() as d:
 p=Path(d)/'Test.swift';p.write_text(f);exe=Path(d)/'test'
 subprocess.run(['swiftc',str(root/'Shared/KillSwitchEntry.swift'),str(p),'-o',str(exe)],check=True)
 subprocess.run([str(exe)],check=True)
