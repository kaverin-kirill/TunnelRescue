import SwiftUI

struct RecoverySettingsView: View {
    @ObservedObject var recovery: AutomaticRecovery
    let tunnels: [Tunnel]
    @State private var draft = RecoverySettings()
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle("Automatically recover stalled connections", isOn: $draft.enabled)
                .toggleStyle(.switch).font(.callout.weight(.semibold))
            Text("Checks every active WireGuard or AmneziaWG connection. After repeated unanswered checks, restarts that connection while retaining firewall protection. Manual disconnects are respected; failed restarts retry with increasing delays.")
                .font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 20) {
                Picker("Check interval", selection: $draft.intervalSeconds) {
                    ForEach([15, 30, 60], id: \.self) { Text("\($0) seconds").tag($0) }
                }
                Stepper("\(draft.failureLimit) failed checks", value: $draft.failureLimit, in: 2...10)
            }.disabled(!draft.enabled)
            Text("New connections get 30 seconds to settle. Full tunnels use small HTTPS checks to Cloudflare and Google; split tunnels use a routed DNS address or the reachable test IP you specify below. Probes are bound to the tunnel and do not use system DNS or proxies. Chains are checked through their exit and recovered together.")
                .font(.caption).foregroundStyle(.secondary)
            Text("Kill Switch stays armed during recovery, Disconnect, and Quit. Turn off Kill Switch for the protected tunnel to restore ordinary internet access. Docker works locally; Wi-Fi devices cannot access its services while protection is armed. Existing connections may reset when protection changes.")
                .font(.caption).foregroundStyle(.secondary)
            Divider()
            ForEach(tunnels) { tunnel in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(tunnel.name).font(.callout.weight(.medium))
                        Spacer()
                        TextField("Automatic, or reachable probe IP", text: Binding(
                            get: { draft.targets[tunnel.id.uuidString] ?? "" },
                            set: { draft.targets[tunnel.id.uuidString] = $0 }
                        )).textFieldStyle(.roundedBorder).frame(width: 280)
                    }
                    Text(recovery.status[tunnel.id] ?? "Waiting for an active connection")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if let message = draft.validationMessage {
                Text(message).font(.caption).foregroundStyle(.red)
            }
            HStack {
                Button("Apply Recovery Settings") { recovery.apply(draft) }
                    .buttonStyle(.borderedProminent)
                    .disabled(draft.validationMessage != nil || draft == recovery.settings)
                Button("Revert") { draft = recovery.settings }
                    .disabled(draft == recovery.settings)
            }
        }.onAppear { draft = recovery.settings }
    }
}
