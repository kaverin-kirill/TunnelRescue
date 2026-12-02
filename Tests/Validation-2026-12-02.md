# TunnelRescue 1.3.1 validation — 2026-12-02

An unattended local run completed in 69.3 seconds on the development Mac.
The controller kept running while Internet access was intentionally blocked;
no manual reconnect, remote command, or Internet control channel was used.
The original earlier runs with user intervention are excluded from this result.

| Check | Result |
| --- | --- |
| Silent transport/data stall | Injected through the existing authenticated helper |
| Automatic recovery | Actual state machine reached its failed-check threshold and restarted the tunnel |
| Protected connectivity after recovery | Host and Docker HTTPS succeeded, with the same VPN exit |
| Manual Disconnect | Host and Docker public HTTPS timed out; local Docker HTTP remained 200 |
| Quit | Tunnel stopped; physical fallback route existed; host and Docker HTTPS still timed out |
| Relaunch before reconnect | Saved guard restored; public traffic remained blocked |
| Reconnect and final restoration | Passed; normal app left connected |
| Continuous physical-interface TCP probes | 281 attempts, zero successful connections |
| Continuous physical-interface DNS probes | Zero replies |
| Spotlight | Exactly one indexed bundle: /Applications/TunnelRescue.app |
| Menu bar | TR text removed from the installed build |
| Signatures | App and nested code passed strict verification |

The test uses a separate recovery settings domain and advances its clock to
exercise the settling period and thresholds without waiting several minutes.
It uses real network probes, the production recovery/Disconnect/Quit methods,
the privileged helper, real firewall changes, and real tunnel restarts. Saved
user recovery preferences are unchanged. A fresh signed local restoration
instance runs in the controller's finally path, including after a failed test.

The original physical-interface bypass was reproduced before the fix using an
ordinary TCP connection to an already routed VPN-server address. The final
QUICK deny blocks later Internet Sharing passes; old floating states are cleared
when policy changes. Docker bridge allowances are limited to virtual members.

Unit/lifecycle checks passed for recovery thresholds/backoff/cancellation,
failed-guard aborts, multi-hop order, persistent Disconnect protection, metadata
recovery, helper access control, managed-tunnel restrictions, helper revision
alignment, and Darwin PF rule parsing. The signed Release/arm64 build passed.

These results cover the tested IPv4 full tunnel and Docker network. This network
has no usable public IPv6 egress, so live IPv6 leak testing was unavailable.
The final deny covers both families. A separate remote Wi-Fi client was not
available; its service access is denied by the physical-interface policy.
