import Foundation

@MainActor
private final class Fixture {
    var now: TimeInterval = 0
    var answers = false
    var restarts = 0
    var restartResult = false
    var duringProbe: (() -> Void)?
    let id = UUID()
    var active = true
    var busy = false
    var interface = "utun41"
    var received: Int64 = 0
    let suite = "TunnelRescue.Test.\(UUID())"
    lazy var defaults = UserDefaults(suiteName: suite)!
    lazy var monitor: AutomaticRecovery = {
        let value = AutomaticRecovery(defaults: defaults, schedulesAutomatically: false)
        value.clock = { [unowned self] in now }
        value.probe = { [unowned self] _, _ in duringProbe?(); return answers }
        value.attach(snapshots: { [unowned self] in [snapshot()] }, restart: { [unowned self] _, valid in
            guard valid() else { return false }
            restarts += 1
            return restartResult
        })
        return value
    }()
    func snapshot(allowed: [String] = ["0.0.0.0/0"], dns: [String] = ["1.1.1.1"], excluded: [String] = []) -> RecoverySnapshot {
        RecoverySnapshot(id: id, name: "Any tunnel", members: [id], active: active, busy: busy,
                         interface: active ? interface : nil, received: received,
                         addresses: ["10.8.1.6/32"], allowed: allowed, excluded: excluded, dns: dns)
    }
    func pass(at time: TimeInterval) async { now = time; await monitor.pass() }
    func finish() { monitor.stop(); defaults.removePersistentDomain(forName: suite) }
}

@main
struct AutomaticRecoveryTests {
    @MainActor static func main() async {
        let grace = Fixture()
        await grace.pass(at: 0); await grace.pass(at: 15)
        precondition(grace.restarts == 0, "Grace period must prevent early reconnects")
        await grace.pass(at: 30); await grace.pass(at: 45)
        precondition(grace.restarts == 0, "Three consecutive failures are required")
        await grace.pass(at: 60)
        precondition(grace.restarts == 1)
        grace.active = false
        await grace.pass(at: 90); await grace.pass(at: 119)
        precondition(grace.restarts == 1, "A failed/inactive tunnel must respect backoff")
        await grace.pass(at: 120)
        precondition(grace.restarts == 2, "Retry must still work when startup left the interface inactive")
        grace.monitor.cancel(grace.id)
        await grace.pass(at: 400)
        precondition(grace.restarts == 2, "Manual disconnect must cancel pending retries")
        grace.finish()

        let locked = Fixture()
        await locked.pass(at: 0); await locked.pass(at: 30); await locked.pass(at: 45); await locked.pass(at: 60)
        locked.received = 5000
        await locked.pass(at: 90); await locked.pass(at: 120)
        precondition(locked.restarts == 2, "Encrypted bytes arriving while the recovery guard is locked must not cancel retries")
        locked.finish()

        let healthy = Fixture()
        await healthy.pass(at: 0); await healthy.pass(at: 30); await healthy.pass(at: 45)
        healthy.answers = true
        await healthy.pass(at: 60)
        healthy.answers = false
        await healthy.pass(at: 75); await healthy.pass(at: 90)
        precondition(healthy.restarts == 0, "A healthy answer must reset the failure streak")
        healthy.finish()

        let cancel = Fixture()
        await cancel.pass(at: 0); await cancel.pass(at: 30); await cancel.pass(at: 45)
        cancel.duringProbe = { cancel.monitor.cancel(cancel.id) }
        await cancel.pass(at: 60)
        precondition(cancel.restarts == 0, "A stale asynchronous probe must not undo a manual stop")
        cancel.finish()

        let disabled = Fixture()
        await disabled.pass(at: 0)
        var settings = disabled.monitor.settings
        settings.enabled = false
        precondition(disabled.monitor.apply(settings) == nil)
        await disabled.pass(at: 100)
        precondition(disabled.restarts == 0)
        disabled.finish()

        let busy = Fixture()
        busy.busy = true
        await busy.pass(at: 0); await busy.pass(at: 500)
        precondition(busy.restarts == 0, "Network changes and other operations must not race recovery")
        busy.finish()

        let changed = Fixture()
        await changed.pass(at: 0); await changed.pass(at: 30); await changed.pass(at: 45)
        changed.interface = "utun42"
        await changed.pass(at: 60)
        precondition(changed.restarts == 0, "A new interface needs a fresh grace period")
        changed.finish()

        let plans = Fixture()
        precondition(plans.snapshot().probes(override: nil).count == 2)
        precondition(plans.snapshot(allowed: ["10.0.0.0/8"], dns: ["10.0.0.53"]).probes(override: nil) == [.ping("10.0.0.53")])
        precondition(plans.snapshot(allowed: ["10.0.0.0/8"]).probes(override: "1.1.1.1").isEmpty,
                     "A split-tunnel probe must never go outside its routed prefixes")
        precondition(plans.snapshot(excluded: ["1.1.1.1/32"]).probes(override: "1.1.1.1").isEmpty)
        precondition(plans.snapshot().probes(override: "10.8.1.6").isEmpty, "Never probe the tunnel's own local address")
        precondition(plans.snapshot(allowed: ["10.0.0.0/8"], dns: []).probes(override: nil).isEmpty,
                     "Unknown private networks need a reachable target instead of invented probes")
        plans.finish()
        precondition(!RecoveryProbeRunner.check(interface: "en0", probes: [.ping("1.1.1.1")]), "Never probe a physical interface")
        let nonce = Data("test nonce".utf8)
        precondition(RecoveryProbeRunner.isEchoReply(Data([0,0,0,0,0,0,0,1]) + nonce, nonce: nonce, ipv6: false))
        precondition(!RecoveryProbeRunner.isEchoReply(Data([3,0,0,0,0,0,0,1]) + nonce, nonce: nonce, ipv6: false), "An unreachable error quoting our probe is not a healthy reply")
        precondition(RecoveryProbeRunner.isEchoReply(Data([129,0,0,0,0,0,0,1]) + nonce, nonce: nonce, ipv6: true))
        precondition(!RecoveryProbeRunner.isEchoReply(Data([1,0,0,0,0,0,0,1]) + nonce, nonce: nonce, ipv6: true))
        precondition(plans.snapshot().probes(override: "127.0.0.1").isEmpty)
        print("PASS: recovery grace, thresholds, health reset, backoff, inactive retry, cancellation, settings, busy state, interface changes and routed targets")
    }
}
