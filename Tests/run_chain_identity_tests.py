#!/usr/bin/env python3
"""A saved chain disabled for automation still has a protected manual session."""
from pathlib import Path
import subprocess,tempfile,sys
root=Path(__file__).resolve().parent.parent
s=(subprocess.check_output(['git','show','b6bf833:WireTunnels/Services/TunnelManager.swift'],text=True,cwd=root) if '--baseline' in sys.argv else (root/'WireTunnels/Services/TunnelManager.swift').read_text())
a=s.index('    private func chain(containing');b=s.index('    /// The chain `tunnelID` belongs',a);automatic=s[a:b]
a=s.index('    private func activeOrBusyChain(containing');b=s.index('    /// Copies `configPath`',a);manual=s[a:b]
f='''import Foundation
private struct Tunnel { let id: UUID; var isActive = false }
private final class Fixture {
 var tunnels: [Tunnel] = []
 var hopChains: [HopChain] = []
 var connectingChains: Set<UUID> = []
 func owner(_ id: UUID) -> UUID? { activeOrBusyChain(containing:id)?.id }
 func automatic(_ id: UUID) -> UUID? { chain(containing:id)?.id }
'''+automatic+manual+'''}
@main struct Tests {
 static func check(_ condition: Bool, _ message: String) { if !condition { print("FAIL: " + message); exit(1) } }
 static func main() {
  let f = Fixture();let hop = UUID(), exit = UUID()
  let chain = HopChain(hopTunnelID:hop,exitTunnelID:exit,isEnabled:false)
  f.hopChains = [chain];f.tunnels = [Tunnel(id:hop),Tunnel(id:exit)]
  check(f.automatic(hop)==nil && f.owner(hop)==nil,"Idle disabled chain must not enable automation")
  f.connectingChains.insert(chain.id)
  check(f.owner(exit)==chain.id,"Manually connecting a disabled chain must still identify its protected exit")
  f.connectingChains.removeAll();f.tunnels[0].isActive=true;f.tunnels[1].isActive=true
  check(f.owner(exit)==chain.id,"A manually active disabled chain must remain a unit")
  check(f.automatic(hop)==nil,"Manual use must not enable automatic rules")
  print("PASS: disabled-for-automation chains retain manual connection ownership and protection")
 }
}
'''
with tempfile.TemporaryDirectory() as d:
 p=Path(d)/'Tests.swift';p.write_text(f);exe=Path(d)/'test'
 subprocess.run(['swiftc',str(root/'WireTunnels/Models/HopChain.swift'),str(p),'-o',str(exe)],check=True)
 sys.exit(subprocess.run([str(exe)]).returncode)
