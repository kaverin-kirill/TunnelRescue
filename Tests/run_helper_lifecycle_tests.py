#!/usr/bin/env python3
"""Run the helper's actual start/stop methods across independent XPC sessions."""
from pathlib import Path
import subprocess,tempfile,re
root=Path(__file__).resolve().parent.parent
s=(root/'WireTunnelsHelper/HelperTool.swift').read_text()
start=s[s.index('    func startTunnel(named '):]
start=start[:start.index('    func prepareTunnelRecovery')]
stop=s[s.index('    func stopTunnel(named '):];stop=stop[:stop.index('    /// One status dump')]
lock=re.search(r'    private static let tunnelLifecycleLock = .*',s)
f=r'''
import Foundation
final class State: @unchecked Sendable {
 static let shared = State(); let lock = NSLock()
 var running = false; var ups = 0; var activeCommands = 0; var maxCommands = 0
 func read() -> Bool { lock.lock(); defer {lock.unlock()}; return running }
 func command(_ up: Bool) {
  lock.lock(); activeCommands += 1; maxCommands = max(maxCommands,activeCommands); if up {ups += 1}; lock.unlock()
  Thread.sleep(forTimeInterval: 0.08)
  lock.lock();running = up;activeCommands -= 1;lock.unlock()
 }
}
enum RuntimeEngine {
 case wg
 static var runtimeDirectories: [URL] { [] }
 static func engine(forConfig: String) -> RuntimeEngine {.wg}
 static func engine(runningAlias: String) -> RuntimeEngine? {.wg}
 var quickTool: String {"quick"}
 var runtimeDirectory: URL {URL(fileURLWithPath:"/fixture")}
}
enum RuntimeConfigLocator {
 static func configPaths(inAll: [URL],resolveConfig: (String)->URL?) throws -> [String:String] {
  State.shared.read() ? ["utun99":"/fixture/Test.conf"] : [:]
 }
}
final class Session: @unchecked Sendable {
 let systemBinDir = URL(fileURLWithPath:"/fixture");let fileManager = FileManager.default
 enum Action {case connect,disconnect}
 func validatedRuntimeConfig(named: String,allowLegacy: Bool)->URL? {URL(fileURLWithPath:"/fixture/Test.conf")}
 func runtimeAccessDenial(for: URL, action: Action)->String? {nil}
 func wireGuardEnvironment(for: RuntimeEngine)->[String:String] {[:]}
 func recoverDNS(token: String? = nil)->(exitCode:Int32,stdout:String,stderr:String) {(0,"","")}
 func reconcileIPv6Services() {}
 func runCommand(executable:URL,arguments:[String],environment:[String:String]? = nil,timeout:Double = 25)->(exitCode:Int32,stdout:String,stderr:String) {
  State.shared.command(arguments[0]=="up");return (0,"","")
 }
 // REAL_METHODS
}
@main struct Test {
 static func main() {
  let group = DispatchGroup()
  for _ in 0..<8 {group.enter();DispatchQueue.global().async {
   Session().startTunnel(named:"Test.conf") {ok,_ in precondition(ok); group.leave()}
  }}
  precondition(group.wait(timeout:.now()+5) == .success)
  precondition(State.shared.ups == 1,"Overlapping starts must create exactly one interface")
  State.shared.maxCommands = 0
  for i in 0..<8 {group.enter();DispatchQueue.global().async {
   let reply: (Bool,String?)->Void = {_,_ in group.leave()}
   if i % 2 == 0 {Session().stopTunnel(named:"Test.conf",reply:reply)}
   else {Session().startTunnel(named:"Test.conf",reply:reply)}
  }}
  precondition(group.wait(timeout:.now()+5) == .success)
  precondition(State.shared.maxCommands == 1,"Start and stop must serialize across sessions")
  print("PASS: concurrent helper sessions create one interface and serialize starts/stops")
 }
}
'''.replace('// REAL_METHODS',(lock.group(0) if lock else '')+'\n'+start+stop)
with tempfile.TemporaryDirectory() as d:
 p=Path(d)/'Test.swift';p.write_text(f);exe=Path(d)/'test'
 subprocess.run(['swiftc','-parse-as-library',str(p),'-o',str(exe)],check=True)
 subprocess.run([str(exe)],check=True,cwd=d)
