#!/usr/bin/env python3
"""Compile the actual Disconnect/finalize methods against a controlled backend."""
from pathlib import Path
import subprocess,tempfile
root=Path(__file__).resolve().parent.parent
s=(root/'WireTunnels/Services/TunnelManager.swift').read_text()
a=s.index('    @discardableResult\n    func disconnectTunnel(');b=s.index('    // MARK: - Config Management',a)
method=s[a:b]
f=(root/'Tests/RecoveryLifecycleTests.swift').read_text()
f=f[:f.index('@main struct RecoveryLifecycleTests')]
f=f.replace('private enum CommandError: Error { case tunnelStartFailed(String) }','private enum CommandError: Error { case tunnelStartFailed(String), killSwitchFailed(String), managedTunnelFailed(String) }\nprivate enum InventoryError: Error { case staleOperation }\nprivate typealias Tunnel = TestTunnel')
f=f.replace('    var isActive = true','''    var isActive = true
    var name = "Test"
    var isKillSwitchEnabled = true
    var inventoryCommand: String? = nil
    var connectedAt: Date? = nil
    var lastHandshake: Date? = nil
    var rxBytes = 0
    var txBytes = 0
    var updatedAt = Date()''',1)
f=f.replace('func error(_ s: String) {}','func error(_ s: String) {}; func warning(_ s: String) {}')
f=f.replace('    func syncRoutes(ownerId:', '    func markManagedTunnelDisconnected(id: UUID) async throws {}\n    func syncRoutes(ownerId:')
f=f.replace('@MainActor private final class Fixture {','''private struct Recovery { func cancel(_ id: UUID) {} }
private struct Network { func userDidDisconnect(_ id: UUID) {} }
private struct Feedback { func disconnected(_ id: UUID) {} }
private struct Notifications { func postDisconnected(tunnelName: String) async throws {} }
@MainActor private final class Fixture {
    var disconnectingTunnels: Set<UUID> = []
    let recovery = Recovery()
    let networkMonitor = Network()
    let connectionFeedback = Feedback()
    let notificationService = Notifications()
    var trafficHistory: [UUID: Int] = [:]
    var trafficSnapshots: [UUID: Int] = [:]
    func protectInventory(_ t: Tunnel) async throws {}
    func checkIPFamilyRoutes() async {}
    func savePersonalTunnelsOnly() {}
    func updateWarnings() {}
    func reportTunnelFailure(_ t: Tunnel, message: String, automatic: Bool) async {}
    func syncKillSwitchState() async -> Bool {
        do { try await commandService.syncKillSwitch(entries: Array(killSwitchLastKnownEntry.values)); return true }
        catch { return false }
    }
''')
a=f.index('    func run() async -> Bool');b=f.index('    // INSERT_REAL_RECOVERY_METHOD',a)
f=f[:a]+method+f[b:].replace('    // INSERT_REAL_RECOVERY_METHOD','',1)
f+='''
@main struct DisconnectTests {
 @MainActor static func main() async {
  let good = Fixture()
  let id = good.tunnels[0].id
  good.killSwitchArmedTunnelIDs.insert(id)
  good.killSwitchLastKnownEntry[id] = KillSwitchEntry(interfaceName: "utun40", endpointHost: "198.51.100.7", endpointPort: 51820,listenPort:40000)
  let stopped = await good.disconnectTunnel(good.tunnels[0])
  precondition(stopped && !good.tunnels[0].isActive)
  precondition(good.commandService.events.first == "guard")
  precondition(good.killSwitchArmedTunnelIDs.contains(id))
  precondition(good.commandService.guards.allSatisfy { !$0.isEmpty && $0.allSatisfy { $0.allowInterface == false } })
  let failed = Fixture(); let failedID = failed.tunnels[0].id
  failed.killSwitchArmedTunnelIDs.insert(failedID)
  failed.killSwitchLastKnownEntry[failedID] = good.killSwitchLastKnownEntry[id]
  failed.commandService.failGuard = true
  let failure = await failed.disconnectTunnel(failed.tunnels[0])
  precondition(!failure && !failed.commandService.events.contains { $0.hasPrefix("stop:") })
  let missing = Fixture()
  let missingResult = await missing.disconnectTunnel(missing.tunnels[0])
  precondition(!missingResult && missing.commandService.events.isEmpty)
  print("PASS: actual Disconnect holds protection before stopping, retains it afterward, and aborts on failed or unknown protection")
 }
}
'''
with tempfile.TemporaryDirectory() as d:
 p=Path(d)/'Test.swift';p.write_text(f)
 exe=Path(d)/'test'
 subprocess.run(['swiftc',str(root/'Shared/KillSwitchEntry.swift'),str(p),'-o',str(exe)],check=True)
 subprocess.run([str(exe)],check=True)
