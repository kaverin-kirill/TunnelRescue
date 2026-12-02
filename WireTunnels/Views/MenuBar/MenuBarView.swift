import SwiftUI
import AppKit
import Charts

struct MenuBarView: View {
    @EnvironmentObject var tunnelManager: TunnelManager
    @EnvironmentObject var dashboardNavigation: DashboardNavigation
    @Environment(\.openWindow) var openWindow
    @Environment(\.openSettings) var openSettings

    private var menuChains: [HopChain] { tunnelManager.hopChains.filter(\.isEnabled) }

    private func chainMembers(_ chain: HopChain) -> (hop: Tunnel?, exit: Tunnel?) {
        (tunnelManager.tunnels.first { $0.id == chain.hopTunnelID },
         tunnelManager.tunnels.first { $0.id == chain.exitTunnelID })
    }

    private var standaloneTunnels: [Tunnel] {
        // Connected and incomplete chains are controlled as a unit. Fully idle
        // members remain available individually, as in the dashboard.
        let grouped = Set(menuChains.filter { chain in
            let members = chainMembers(chain)
            return members.hop?.isActive == true || members.exit?.isActive == true || tunnelManager.isHopChainBusy(chain)
        }.flatMap { [$0.hopTunnelID, $0.exitTunnelID] })
        return tunnelManager.tunnels.filter { !grouped.contains($0.id) }
    }

    private var activeTunnels: [Tunnel] { standaloneTunnels.filter(\.isActive) }
    private var inactiveTunnels: [Tunnel] { standaloneTunnels.filter { !$0.isActive } }

    private var hasInactiveFavorites: Bool {
        tunnelManager.favoriteTunnels.contains { !$0.isActive }
    }

    private func isBusy(_ tunnel: Tunnel) -> Bool {
        let status = tunnelManager.connectionStatus(for: tunnel)
        return status == .connecting || status == .reconnecting
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {

            // Header row with app name and warning badge
            HStack {
                Text("TunnelRescue")
                    .font(.headline)
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
                    .padding(.bottom, 4)

                Spacer()

                if !tunnelManager.activeWarnings.isEmpty {
                    HStack(spacing: 4) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.yellow)
                            .font(.caption)
                        Text("\(tunnelManager.activeWarnings.count)")
                            .font(.caption.bold())
                            .foregroundStyle(.yellow)
                    }
                    .padding(.top, 8)
                    .padding(.trailing, 12)
                }
            }

            Divider()
                .padding(.vertical, 2)

            if let notice = MenuBarSetupNotice(
                environment: tunnelManager.environment,
                isInitialized: tunnelManager.isInitialized,
                helperRequiresApproval: tunnelManager.helperRequiresApproval
            ) {
                VStack(alignment: .leading, spacing: 6) {
                    Label(notice.title, systemImage: "exclamationmark.triangle")
                        .font(.callout.weight(.semibold))
                    Text(notice.message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if notice.showsSettingsButton {
                        Button("Open Settings") { openSetupSettings() }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                Divider()
            }

            ForEach(standaloneTunnels.filter { tunnelManager.connectionStatus(for: $0) != nil }) { tunnel in
                if let status = tunnelManager.connectionStatus(for: tunnel) {
                    HStack(spacing: 8) {
                        Image(systemName: status.systemImage)
                            .foregroundStyle(status == .connectionLost ? Color.red : Color.orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(tunnel.name)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Text(status.description)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if status == .connectionLost {
                            Button("Retry") {
                                Task { await tunnelManager.connectTunnel(tunnel) }
                            }
                            .buttonStyle(.borderless)
                            .help("Retry connection for \(tunnel.name)")
                            .accessibilityLabel("Retry connection for \(tunnel.name)")
                        }
                        Button("Details") { openDashboard(tunnelID: tunnel.id) }
                        .buttonStyle(.borderless)
                        .help("Open details for \(tunnel.name)")
                        .accessibilityLabel("Open Details for \(tunnel.name)")
                    }
                    .font(.callout)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                }
            }

            if !menuChains.isEmpty {
                HStack {
                    SectionHeader(title: "Multi-Hop")
                    Spacer()
                    Button("Manage…", action: openChains)
                        .buttonStyle(.borderless)
                        .font(.caption)
                        .padding(.trailing, 12)
                }
                ForEach(menuChains) { chain in
                    let members = chainMembers(chain)
                    HopChainMenuRow(
                        hop: members.hop,
                        exit: members.exit,
                        isBusy: tunnelManager.isHopChainBusy(chain),
                        canConnect: tunnelManager.canConnectTunnels,
                        isShuttingDown: tunnelManager.isShuttingDown
                    ) {
                        Task {
                            // Read current state when the action begins; a partially
                            // connected chain must tear down before it can reconnect.
                            let live = chainMembers(chain)
                            if live.hop?.isActive == true || live.exit?.isActive == true {
                                await tunnelManager.disconnectHopChain(chain)
                            } else {
                                await tunnelManager.connectHopChain(chain)
                            }
                        }
                    }
                }
                Divider().padding(.vertical, 2)
            }

            // Connected section
            if !activeTunnels.isEmpty {
                SectionHeader(title: "Connected")

                let showCharts = activeTunnels.count <= 2
                ForEach(activeTunnels) { tunnel in
                    let leaks = tunnelManager.ipFamilyLeaks[tunnel.id] ?? []
                    if showCharts {
                        TunnelMenuRowWithChart(
                            tunnel: tunnel,
                            samples: tunnelManager.trafficHistory[tunnel.id] ?? [],
                            isBusy: isBusy(tunnel),
                            leaks: leaks,
                            detailAction: { openDashboard(tunnelID: tunnel.id) }
                        ) {
                            Task { await tunnelManager.disconnectTunnel(tunnel) }
                        }
                    } else {
                        TunnelMenuRow(
                            tunnel: tunnel,
                            isActive: true,
                            isBusy: isBusy(tunnel),
                            leaks: leaks,
                            detailAction: { openDashboard(tunnelID: tunnel.id) }
                        ) {
                            Task { await tunnelManager.disconnectTunnel(tunnel) }
                        }
                    }
                    ForEach(tunnelManager.ipFamilyLeakWarnings[tunnel.id] ?? [], id: \.self) { leak in
                        IPFamilyLeakNotice(
                            leak: leak,
                            unavailableReason: tunnelManager.ipFamilyLeakFixUnavailableReason(for: tunnel, leak: leak),
                            fixAction: { Task { await tunnelManager.fixIPFamilyLeak(for: tunnel, leak: leak) } },
                            editAction: { openDashboard(tunnelID: tunnel.id) }
                        )
                    }
                }

                Divider()
                    .padding(.vertical, 2)
            }

            // Disconnected section
            if !inactiveTunnels.isEmpty {
                SectionHeader(title: "Disconnected")

                ForEach(inactiveTunnels) { tunnel in
                    TunnelMenuRow(
                        tunnel: tunnel,
                        isActive: false,
                        canConnect: tunnelManager.canConnectTunnels,
                        isBusy: isBusy(tunnel),
                        detailAction: { openDashboard(tunnelID: tunnel.id) }
                    ) {
                        Task { await tunnelManager.connectTunnel(tunnel) }
                    }
                }

                Divider()
                    .padding(.vertical, 2)
            }

            // Empty state
            if tunnelManager.tunnels.isEmpty {
                Text("No tunnels configured")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)

                Divider()
                    .padding(.vertical, 2)
            }

            // Bulk actions
            if hasInactiveFavorites {
                MenuActionButton(label: "Start Favorites", systemImage: "star.fill") {
                    Task { await tunnelManager.startAllFavorites() }
                }
                .disabled(!tunnelManager.canConnectTunnels)
                .help(tunnelManager.connectionUnavailableReason ?? "Start favorite tunnels")
            }

            if tunnelManager.hasActiveTunnels {
                MenuActionButton(label: "Stop All", systemImage: "stop.circle", role: .destructive) {
                    Task { await tunnelManager.stopAllActive() }
                }
                .disabled(tunnelManager.isShuttingDown || tunnelManager.tunnels.contains { tunnelManager.isTunnelBusy($0.id) }
                          || menuChains.contains { tunnelManager.isHopChainBusy($0) })
            }

            Divider()
                .padding(.vertical, 2)

            // Navigation actions
            MenuActionButton(label: "Open Dashboard", systemImage: "gauge.with.dots.needle.33percent") {
                openDashboard()
            }

            if menuChains.isEmpty {
                MenuActionButton(label: "Multi-Hop…", systemImage: "arrow.triangle.branch", action: openChains)
            }

            MenuActionButton(label: "Settings", systemImage: "gear") {
                MenuBarDismissalController.performNavigation {
                    NSApp.activate(ignoringOtherApps: true)
                    openSettings()
                }
            }

            Divider()
                .padding(.vertical, 2)

            MenuActionButton(label: "Quit", systemImage: "power") {
                NSApplication.shared.terminate(nil)
            }

            // Loading indicator at bottom
            if tunnelManager.isLoading {
                HStack(spacing: 6) {
                    ProgressView()
                        .scaleEffect(0.6)
                    Text("Updating…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
            }
        }
        .frame(width: 300)
        .padding(.bottom, 4)
        .background(MenuBarClickAwayDismissal().frame(width: 0, height: 0))
        .alert("TunnelRescue Error", isPresented: managerErrorBinding) {
            Button("OK") {
                tunnelManager.errorMessage = nil
            }
        } message: {
            Text(tunnelManager.errorMessage ?? "")
        }
    }

    private var managerErrorBinding: Binding<Bool> {
        Binding(
            get: { tunnelManager.errorMessage != nil },
            set: { isPresented in
                guard !isPresented else { return }
                tunnelManager.errorMessage = nil
            }
        )
    }

    private func openChains() {
        openDashboard(sidebar: .multiHop)
    }

    private func openSetupSettings() {
        NSApp.activate(ignoringOtherApps: true)
        openSettings()
    }

    private func openDashboard(tunnelID: UUID? = nil, sidebar: SidebarItem? = nil) {
        MenuBarDismissalController.performNavigation {
            NSApp.activate(ignoringOtherApps: true)
            openWindow(id: "dashboard")
            if let sidebar { dashboardNavigation.requestSidebar(sidebar) }
            if let tunnelID {
                dashboardNavigation.requestTunnel(tunnelID)
            }
            DispatchQueue.main.async {
                NSApp.windows
                    .filter { $0.title == "TunnelRescue" }
                    .forEach {
                        $0.deminiaturize(nil)
                        $0.makeKeyAndOrderFront(nil)
                    }
            }
        }
    }
}

// MARK: - Helpers

private func networksLabel(for tunnel: Tunnel, leaks: [IPFamilyLeak]) -> String {
    let ips = tunnel.allowedIPs
    guard !ips.isEmpty else { return "" }
    if let label = IPFamilyLeakDetector.routeLabel(allowedIPs: ips, leaks: leaks) { return label }
    if ips.count == 1 { return ips[0] }
    if ips.count == 2 { return ips.joined(separator: ", ") }
    return "\(ips[0]) +\(ips.count - 1) more"
}

private func tunnelInfoLine(for tunnel: Tunnel, leaks: [IPFamilyLeak]) -> String {
    var parts: [String] = []
    if let firstAddr = tunnel.address?.first { parts.append(firstAddr) }
    let nets = networksLabel(for: tunnel, leaks: leaks)
    if !nets.isEmpty { parts.append(nets) }
    if let connectedAt = tunnel.connectedAt {
        parts.append("⏱ \(formatDuration(since: connectedAt))")
    }
    return parts.joined(separator: " · ")
}

// MARK: - Supporting Views

private struct IPFamilyLeakNotice: View {
    let leak: IPFamilyLeak
    let unavailableReason: IPFamilyLeakFix.UnavailableReason?
    let fixAction: () -> Void
    let editAction: () -> Void

    private var message: String {
        if unavailableReason == nil, let fix = leak.fixDescription { return "\(leak.problem) \(fix)" }
        if unavailableReason == .dnsUsesFamily {
            return "\(leak.problem) \(IPFamilyLeakFix.dnsUnavailableMessage(for: leak.family))"
        }
        return leak.problem
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(leak.title, systemImage: "exclamationmark.triangle.fill")
                .font(.callout.weight(.semibold))
                .foregroundStyle(.yellow)
            Text(message)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                if unavailableReason == nil {
                    Button("Disable \(leak.family.displayName)", action: fixAction)
                        .buttonStyle(.borderedProminent)
                }
                Button("Edit Tunnel…", action: editAction)
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

private struct SectionHeader: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.top, 4)
            .padding(.bottom, 2)
    }
}

private struct HopChainMenuRow: View {
    let hop: Tunnel?
    let exit: Tunnel?
    let isBusy: Bool
    let canConnect: Bool
    let isShuttingDown: Bool
    let action: () -> Void

    private var isOn: Bool { hop?.isActive == true || exit?.isActive == true }
    private var complete: Bool { hop?.isActive == true && exit?.isActive == true }
    private var name: String { "\(hop?.name ?? "Missing tunnel") → \(exit?.name ?? "Missing tunnel")" }
    private var status: String {
        if isBusy { return "Working…" }
        if hop == nil || exit == nil { return "Tunnel missing" }
        if complete { return "Connected" }
        if isOn { return "Incomplete — disconnect to reset" }
        return "Disconnected"
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.triangle.branch")
                .foregroundStyle(complete ? Color.green : (isOn ? Color.orange : Color.secondary))
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.body).lineLimit(1).truncationMode(.middle)
                Text(status).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            if isBusy { ProgressView().controlSize(.small) }
            Toggle(isOn: Binding(get: { isOn }, set: { value in
                if value != isOn { action() }
            })) {
                Text("Chain connection")
            }
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            .disabled(isBusy || isShuttingDown || (!isOn && (!canConnect || hop == nil || exit == nil)))
            .help(isOn ? "Disconnect both hops" : "Connect entry, then exit")
            .accessibilityLabel("Multi-hop connection for \(name)")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }
}

private struct TunnelMenuRow: View {
    let tunnel: Tunnel
    let isActive: Bool
    var canConnect = true
    let isBusy: Bool
    var leaks: [IPFamilyLeak] = []
    let detailAction: () -> Void
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Circle()
                    .fill(isActive ? Color.green : Color.secondary)
                    .frame(width: 8, height: 8)

                Text(tunnel.name)
                    .font(.body)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer()

                Button(action: detailAction) {
                    Label("Open Details", systemImage: "info.circle")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .help("Open details for \(tunnel.name)")
                .accessibilityLabel("Open Details for \(tunnel.name)")

                Toggle(isOn: Binding(
                    get: { isActive },
                    set: { newValue in
                        if newValue != isActive {
                            action()
                        }
                    }
                )) {
                    Text("Connection")
                }
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .disabled(isBusy || (!isActive && !canConnect))
                .accessibilityLabel("Connection for \(tunnel.name)")
            }

            if isActive {
                let info = tunnelInfoLine(for: tunnel, leaks: leaks)
                if !info.isEmpty {
                    Text(info)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .padding(.leading, 16)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}

private struct TunnelMenuRowWithChart: View {
    let tunnel: Tunnel
    let samples: [TrafficSample]
    let isBusy: Bool
    var leaks: [IPFamilyLeak] = []
    let detailAction: () -> Void
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            // Name row
            HStack(spacing: 8) {
                Circle()
                    .fill(Color.green)
                    .frame(width: 8, height: 8)
                Text(tunnel.name)
                    .font(.body)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Button(action: detailAction) {
                    Label("Open Details", systemImage: "info.circle")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .help("Open details for \(tunnel.name)")
                .accessibilityLabel("Open Details for \(tunnel.name)")
                Toggle(isOn: Binding(
                    get: { true },
                    set: { isConnected in
                        if !isConnected {
                            action()
                        }
                    }
                )) {
                    Text("Connection")
                }
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .disabled(isBusy)
                .accessibilityLabel("Connection for \(tunnel.name)")
            }

            // Info: own IP · networks · duration
            let info = tunnelInfoLine(for: tunnel, leaks: leaks)
            if !info.isEmpty {
                Text(info)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.leading, 16)
            }

            if !samples.isEmpty {
                // RX row
                HStack(spacing: 6) {
                    sparkline(samples.map(\.rxRate), color: .green)
                        .frame(width: 80, height: 18)
                    VStack(alignment: .leading, spacing: 0) {
                        Text("↓ \(formatBytes(Int64(samples.last?.rxRate ?? 0)))/s")
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.green)
                        Text(formatBytes(tunnel.rxBytes) + " total")
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                    }
                }

                // TX row
                HStack(spacing: 6) {
                    sparkline(samples.map(\.txRate), color: .blue)
                        .frame(width: 80, height: 18)
                    VStack(alignment: .leading, spacing: 0) {
                        Text("↑ \(formatBytes(Int64(samples.last?.txRate ?? 0)))/s")
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.blue)
                        Text(formatBytes(tunnel.txBytes) + " total")
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
    }

    @ViewBuilder
    private func sparkline(_ values: [Double], color: Color) -> some View {
        let indexed = Array(values.enumerated())
        Chart(indexed, id: \.offset) { i, v in
            AreaMark(x: .value("i", i), y: .value("v", v))
                .foregroundStyle(color.opacity(0.2))
            LineMark(x: .value("i", i), y: .value("v", v))
                .foregroundStyle(color)
                .lineStyle(StrokeStyle(lineWidth: 1))
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartLegend(.hidden)
    }
}

private struct MenuActionButton: View {
    let label: String
    let systemImage: String
    var role: ButtonRole? = nil
    let action: () -> Void

    var body: some View {
        Button(role: role, action: action) {
            MenuActionLabel(label: label, systemImage: systemImage)
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct MenuActionLabel: View {
    let label: String
    let systemImage: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage)
                .frame(width: 16)
            Text(label)
            Spacer()
        }
        .contentShape(Rectangle())
    }
}
