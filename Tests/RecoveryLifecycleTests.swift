import Foundation

private enum Scope { case personal, managed }
private struct Policy { var usersCanConnect = true; var usersCanDisconnect = true }
private struct TestTunnel {
    let id = UUID()
    var scope = Scope.personal
    var managedPolicy: Policy? = nil
    var interfaceName: String? = "utun40"
    var endpoint: String? = "198.51.100.7:51820"
    var runtimeConfigPath: String? = nil
    var configPath = "Test.conf"
    var isActive = true
    var excludedRoutes: [String] = []
}
private struct TestChain { let id = UUID(); let hopTunnelID: UUID; let exitTunnelID: UUID }
private struct RouteEntry {}
private enum CommandError: Error { case tunnelStartFailed(String) }
private struct TestLog { func info(_ s: String) {}; func error(_ s: String) {} }
private struct LiveStatus { var listenPort = 40000 }
private struct TestMonitor { var statusMap: [String: LiveStatus] = ["utun40": LiveStatus(), "utun41": LiveStatus(listenPort: 40001), "utun80": LiveStatus(listenPort: 40002), "utun81": LiveStatus(listenPort: 40003)] }

@MainActor private final class Commands {
    var events: [String] = []
    var guards: [[KillSwitchEntry]] = []
    var failGuard = false
    var failStart = false
    var onStop: ((String) -> Void)?
    var onStart: ((String) -> Void)?
    func syncKillSwitch(entries: [KillSwitchEntry]) async throws {
        events.append("guard")
        if failGuard { throw CommandError.tunnelStartFailed("PF failed") }
        guards.append(entries)
    }
    func stopTunnel(configPath: String) async throws { events.append("stop:" + configPath); onStop?(configPath) }
    func prepareTunnelRecovery(configPath: String) async throws { events.append("freeze:" + configPath) }
    func startTunnel(configPath: String) async throws {
        events.append("start:" + configPath)
        if failStart { throw CommandError.tunnelStartFailed("start failed") }
        onStart?(configPath)
    }
    func syncRoutes(ownerId: UUID, entries: [RouteEntry]) async throws {
        events.append(entries.isEmpty ? "clear-chain-route" : "restore-chain-route")
    }
}

@MainActor private final class Fixture {
    var tunnels: [TestTunnel]
    let commandService = Commands()
    let log = TestLog()
    var statusMonitor = TestMonitor()
    var recoveryChains: [UUID: TestChain] = [:]
    var chain: TestChain?
    var canConnectTunnels = true
    var isShuttingDown = false
    var isRestartingActiveTunnelInterfaces = false
    var isPreparingRecoveryEndpoints = false
    var pollingInProgress = false
    var currentUserIsAdministrator = true
    var connectingTunnels: Set<UUID> = []
    var connectingChains: Set<UUID> = []
    var killSwitchLastKnownEntry: [UUID: KillSwitchEntry] = [:]
    var killSwitchArmedTunnelIDs: Set<UUID> = []
    var valid = true
    init(chain: Bool = false) {
        var hop = TestTunnel(); hop.configPath = "Hop.conf"
        var exit = TestTunnel(); exit.configPath = "Exit.conf"; exit.interfaceName = "utun41"
        tunnels = chain ? [hop, exit] : [hop]
        if chain { self.chain = TestChain(hopTunnelID: hop.id, exitTunnelID: exit.id) }
        commandService.onStop = { [unowned self] path in
            let i = tunnels.firstIndex { $0.configPath == path }!; tunnels[i].isActive = false
        }
        commandService.onStart = { [unowned self] path in
            let i = tunnels.firstIndex { $0.configPath == path }!; tunnels[i].isActive = true; tunnels[i].interfaceName = "utun\(80+i)"
        }
    }
    func isTunnelBusy(_ id: UUID) -> Bool { connectingTunnels.contains(id) }
    func activeOrBusyChain(containing id: UUID) -> TestChain? { chain }
    static func parseEndpoint(_ s: String) -> (host: String, port: Int)? { ("198.51.100.7", 51820) }
    func refreshStatus(reportError: Bool) async -> Bool { true }
    func exitRouteEntry(exitTunnel: TestTunnel, hopInterfaceName: String) async -> RouteEntry? { RouteEntry() }
    func syncSplitDNSState() async {}
    func syncExcludedRoutes(for tunnel: TestTunnel) async {}
    func run() async -> Bool {
        await recoverStalledConnection(id: tunnels.last!.id, valid: { [unowned self] in valid })
    }
    private func persistKillSwitchGuard() {}
    // INSERT_REAL_RECOVERY_METHOD
}

@main struct RecoveryLifecycleTests {
    @MainActor static func main() async {
        let blocked = Fixture(); blocked.commandService.failGuard = true
        precondition(!(await blocked.run()))
        precondition(!blocked.commandService.events.contains(where: { $0.hasPrefix("stop:") }), "Firewall failure must abort before disconnect")

        let failed = Fixture(); failed.commandService.failStart = true
        precondition(!(await failed.run()))
        precondition(!failed.killSwitchArmedTunnelIDs.isEmpty)
        precondition(failed.commandService.guards.last!.allSatisfy { $0.allowInterface == false }, "Failed restart must remain locked")

        let good = Fixture()
        precondition(await good.run())
        precondition(good.commandService.events.first == "guard")
        precondition(good.commandService.guards.first!.allSatisfy { $0.allowInterface == false })
        precondition(good.commandService.guards.last!.first!.interfaceName == "utun80")
        precondition(good.commandService.guards.last!.first!.allowInterface == true)
        precondition(!good.killSwitchArmedTunnelIDs.isEmpty)

        let draining = Fixture(); draining.pollingInProgress = true
        draining.commandService.onStop = { _ in precondition(!draining.pollingInProgress, "An old polling snapshot must finish before the interface stops") }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 50_000_000)
            draining.pollingInProgress = false
        }
        precondition(await draining.run())

        let cancelled = Fixture()
        cancelled.commandService.onStop = { _ in cancelled.valid = false }
        precondition(!(await cancelled.run()))
        precondition(!cancelled.commandService.events.contains(where: { $0.hasPrefix("start:") }), "Cancellation after stop must never reconnect")

        let shared = Fixture(); shared.currentUserIsAdministrator = false
        shared.tunnels[0].scope = .managed; shared.tunnels[0].managedPolicy = Policy(usersCanConnect: true, usersCanDisconnect: false)
        precondition(!(await shared.run())); precondition(shared.commandService.events.isEmpty)

        let chained = Fixture(chain: true)
        precondition(await chained.run())
        let events = chained.commandService.events
        precondition(events.firstIndex(of: "stop:Exit.conf")! < events.firstIndex(of: "stop:Hop.conf")!)
        precondition(events.firstIndex(of: "start:Hop.conf")! < events.firstIndex(of: "restore-chain-route")!)
        precondition(events.firstIndex(of: "restore-chain-route")! < events.firstIndex(of: "start:Exit.conf")!)
        let exitEntry = chained.commandService.guards.last!.first { $0.interfaceName == "utun81" }!
        precondition(exitEntry.transportInterfaceName == "utun80", "Exit transport must stay bound to its rebuilt hop")
        print("PASS: actual manager recovery preserves protection, aborts on PF failure, locks failed starts, respects cancellation and policy, and rebuilds chains in order")
    }
}
