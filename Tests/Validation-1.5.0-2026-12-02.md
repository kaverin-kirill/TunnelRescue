# TunnelRescue 1.5.0 validation — 2026-12-02

The final unattended IPv4 run passed in 81.2 seconds. No manual tunnel
toggle or Internet control channel was required. NE was restored afterward.

| Check | Result |
| --- | --- |
| Automatic recovery from an injected silent stall | Passed |
| Manual Reconnect using the production button action | Passed; guarded before stop, connectivity restored |
| Manual Disconnect | Host and Docker public HTTPS blocked; local Docker HTTP stayed 200 |
| Normal Quit | Guard retained; public HTTPS blocked with a physical fallback route present |
| Relaunch before reconnect | Guard restored; public traffic still blocked |
| Reconnect after relaunch | Passed |
| Direct physical-interface TCP connections | 0 successful connections out of 328 attempts |
| Direct physical-interface DNS | 0 replies |
| Final connection restoration | Passed |

Unit/lifecycle tests also passed for failed guards (abort before stop), failed
restarts (retain held protection), chain stop/start order, managed permissions,
operation overlap, and manual use of chains disabled for automatic connection.
The old chain-identity implementation fails the disabled-chain regression test.

Both actual quick-script route monitors passed the reused-interface regression:
a stale monitor cannot change routes or clean up another socket generation.
The old scripts fail this test. Status polling is paused/drained during protected
restarts to avoid applying an old snapshot to a replacement interface.

The Release/arm64 build and strict app signature checks passed. The installed
app's Reconnect control was observed in the native UI. Saved chains now appear
directly under Connected/Disconnected instead of requiring a navigation button.

The recovery test advances only its test clock; real probes, helpers, interfaces,
and firewall changes execute. Earlier failed diagnostic runs are not counted as
passes. The final result is the run described above.

A live public IPv6 connection was unavailable. The firewall deny covers both
families, but only IPv4 egress was live-tested. This is not a boot-time firewall:
see KILL_SWITCH_BEHAVIOUR.md for the initial-connection and reboot gaps.
