# Kill-switch behavior

This describes TunnelRescue's current implementation. A saved Kill Switch setting
and an already armed firewall guard are different things. The guard is armed after
an ordinary connection is brought up, or before the interface is stopped for a
protected reconnect. It is not a permanent boot-time firewall.

For one protected connection (a single tunnel or a chain), with protection armed:

| State | Behavior |
| --- | --- |
| Connected and healthy | Internet traffic can use the permitted tunnel interface. Direct physical-interface Internet traffic is blocked. |
| Stalled: little outgoing, no incoming | The guard remains. Automatic recovery runs while the app is running; Reconnect is also available. A stall does not open a direct fallback. |
| Reconnecting | The held guard is confirmed and old connection states are cleared before stopping anything. New interfaces are allowed only after matching their runtime identity. Chains stop exit first and start entry first. |
| Reconnect fails | Protection is retained. The app does not intentionally restore ordinary Internet as a fallback. |
| Tunnel or chain switched off | Protection remains armed; Internet stays blocked until a protected connection is restored or its guard is explicitly released. |
| Dashboard window closed | The menu bar app continues running; protection and automatic recovery continue. |
| Normal Quit | Tunnels are stopped; the guard remains in the kernel. Automatic recovery stops with the app. |
| App crashes or is force-quit | Kernel rules remain until reset/reboot. The independent tunnel process can keep running; automatic recovery requires the app to run again. |
| App relaunched after Quit/crash | Saved held entries are restored without first flushing protection; verified active interfaces are then allowed. |

## Important gaps and exceptions

- **Before the first guard is armed:** merely having Kill Switch enabled in a
  saved, disconnected profile does not block ordinary Internet. An initial
  connection with no existing guard has an unprotected setup window.
- **After a Mac reboot:** custom kernel rules are not a persisted boot policy.
  This app cannot guarantee protection before it starts and restores the guard.
- Turning Kill Switch off releases that profile's guard. Other armed profiles can
  still restrict traffic. With no guard left, ordinary Internet is permitted.
- Manual Reconnect creates temporary protection even for a profile with Kill
  Switch off. A successful restart removes a newly created temporary guard;
  failure retains it. Automatic recovery can also retain a safety guard. If a
  guard is held while its setting is already off, toggle the setting on and off
  to explicitly release it.
- If several tunnel interfaces are permitted, another permitted VPN can still
  carry traffic while one connection is down. The firewall blocks physical
  fallback; it does not select which permitted VPN an application uses.
- Loopback and Docker's virtual bridge remain available. Docker's public Internet
  traffic still needs a permitted VPN. Wi-Fi clients cannot access published
  services while the guard is armed. DHCP and IPv6 neighbor-discovery control
  traffic are allowed to maintain the physical link.
- Another privileged application can change the shared system firewall. This is
  not protection against an administrator deliberately removing its rules.

The rules cover IPv4 and IPv6. Live tests on this Mac cover IPv4; a public IPv6
connection was not available for a live IPv6 leak test.
