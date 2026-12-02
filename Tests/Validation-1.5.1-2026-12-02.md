# TunnelRescue 1.5.1 validation — 2026-12-02

## Firewall audit and unused process

The privileged snapshot confirmed PF enabled and the TunnelRescue anchor ending
in `block drop quick all`, before the Internet Sharing anchor. The later broad
Sharing passes therefore cannot override the guard. Root UDP transport is limited
to the active tunnel's listen port and endpoint; loopback and the active tunnel
are allowed. DHCP and IPv6 neighbor discovery exceptions remain.

The extra AmneziaWG interface had no peers, addresses, routes, or configuration
alias. It was an unconfigured leftover, not a second configured NE identity.
Cleanup rechecked all four conditions and the active guard before removing only
its socket. The interface exited, the endpoint route remained unchanged, NE HTTPS
returned 200, and all 40 physical-interface TCP attempts were blocked. No PF rules
were changed. The PF memory counter remained 66297 across the cleanup sample;
there was no new allocation failure during that observation.

## Reproduced defects and fixes

The helper's real start/stop methods were exercised across independent session
objects. Before the fix, concurrent starts created more than one interface.
A process-wide lifecycle lock now serializes start, preparation and stop, and a
repeated start with a verified live alias is idempotent. The regression passes.

The first live recovery test then failed closed: the restarted VPN's endpoint
route pointed into the tunnel itself. Public host and Docker HTTPS timed out,
while local Docker HTTP remained 200. The local controller restored NE without
user interaction. No direct physical TCP connections or DNS replies were observed.
This failed test is not counted as a pass.

A quick-script regression reproduced shutdown returning before its old route
monitor completed cleanup. That cleanup can delete a replacement's shared endpoint
route even when the replacement uses a different utun name. Both engines now
record their monitor PID and wait for cleanup during shutdown and before startup.
A bounded wait aborts rather than reporting successful shutdown while cleanup is
still running. The tests cover delayed cleanup and a monitor that fails to finish.
The existing socket-generation protection remains in place.

## Validation

Release arm64 build and strict installed-app signature verification passed.
Helper protocol revision is `tunnelrescue-firewall-v5`.

The helper concurrency, route-monitor identity/shutdown, protected recovery,
manual reconnect, disconnect, helper access-control, managed-helper safety, and
helper-version alignment regressions passed.

The final unattended IPv4 integration run passed in 96.0 seconds. Automatic
recovery, manual reconnect, disconnect, Quit, protected relaunch and final
restoration all passed. Host and Docker public HTTPS failed while disconnected;
local Docker HTTP stayed 200. Physical probes recorded 0 successful TCP
connections in 380 attempts and 0 DNS replies. Endpoint route snapshots after
automatic and manual reconnect both pointed to the physical gateway, while
public traffic used the tunnel. A separate transition reconnect also passed
(116 TCP attempts, 0 connections, 0 DNS replies). No manual tunnel toggle was
required.

A build-triggered stall has not been captured: these findings do not
establish that Android builds caused either defect. Public IPv6 remains untested;
initial-connection and reboot limitations remain documented in
`KILL_SWITCH_BEHAVIOUR.md`.
