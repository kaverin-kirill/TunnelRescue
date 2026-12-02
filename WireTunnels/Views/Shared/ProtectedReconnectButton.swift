import SwiftUI

struct ProtectedReconnectButton: View {
    @EnvironmentObject private var manager: TunnelManager
    let tunnel: Tunnel
    var chain: HopChain? = nil

    private var label: String {
        if let chain = chain ?? manager.reconnectChain(for: tunnel) {
            let hop = manager.tunnels.first { $0.id == chain.hopTunnelID }?.name ?? "entry"
            let exit = manager.tunnels.first { $0.id == chain.exitTunnelID }?.name ?? "exit"
            return "Reconnect \(hop) → \(exit)"
        }
        return "Reconnect \(tunnel.name)"
    }
    var body: some View {
        Button { Task {
            if let chain { await manager.reconnectHopChain(chain) }
            else { await manager.reconnectTunnel(tunnel) }
        } } label: {
            Label("Reconnect", systemImage: "arrow.clockwise")
        }
        .buttonStyle(.borderless).controlSize(.small).font(.caption)
        .disabled(chain.map { !manager.canReconnectHopChain($0) } ?? !manager.canReconnectTunnel(tunnel))
        .help("\(label) with firewall protection")
        .accessibilityLabel(label)
    }
}
