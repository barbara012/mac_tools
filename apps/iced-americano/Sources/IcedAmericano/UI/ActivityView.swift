import AppKit
import IcedAmericanoCore
import SwiftUI

private enum ActivityMode: String, CaseIterable, Identifiable {
    case active = "活跃流"
    case history = "最近记录"
    case logs = "实时日志"
    var id: String { rawValue }
}

struct ActivityView: View {
    @Bindable var state: AppState
    var isActiveTab: Bool = true
    @Environment(\.colorScheme) private var scheme

    @State private var mode: ActivityMode = .active
    @State private var searchText = ""
    @State private var logLevelFilter = "ALL"
    @State private var selectedConnectionID: String?
    @Namespace private var tabNS

    private var displayedConnections: [ActiveConnection] {
        let base = (mode == .active) ? state.activeConnections : state.recentClosedConnections
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return base }
        return base.filter { c in
            c.host.lowercased().contains(q) ||
            c.destinationIP.lowercased().contains(q) ||
            c.process.lowercased().contains(q) ||
            c.primaryPolicy.lowercased().contains(q) ||
            c.displayRule.lowercased().contains(q)
        }
    }

    private var maxRowBytes: Int64 {
        max(1024, displayedConnections.map { $0.downloadBytes + $0.uploadBytes }.max() ?? 1024)
    }

    private var selectedConnection: ActiveConnection? {
        guard let id = selectedConnectionID else { return nil }
        return state.activeConnections.first(where: { $0.id == id })
            ?? state.recentClosedConnections.first(where: { $0.id == id })
    }

    private var filteredLogs: [CoreLogEntry] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return state.logs.filter { entry in
            let levelOk = logLevelFilter == "ALL" || entry.level.contains(logLevelFilter)
            let queryOk = q.isEmpty || entry.payload.lowercased().contains(q)
            return levelOk && queryOk
        }
    }

    var body: some View {
        if !isActiveTab {
            Color.clear
        } else {
            ZStack(alignment: .trailing) {
                VStack(spacing: 0) {
                    headerStrip
                        .padding(.horizontal, 24)
                        .padding(.top, 62)
                        .padding(.bottom, 14)

                    if mode == .logs {
                        logsStream
                    } else {
                        radarConnectionsStream
                    }
                }

                // Floating Translucent Liquid Glass Connection Inspector Drawer
                if let conn = selectedConnection {
                    floatingInspectorDrawer(conn)
                        .padding(.top, 64)
                        .padding(.bottom, 90)
                        .padding(.trailing, 20)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.30, dampingFraction: 0.80), value: selectedConnectionID)
        }
    }

    private var headerStrip: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("流量雷达")
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                Text(state.isRunning
                     ? "\(state.activeConnections.count) 条活跃 · ↓ \(Formatters.formatBytes(state.totalDownloadBytes)) · ↑ \(Formatters.formatBytes(state.totalUploadBytes))"
                     : "启动后实时追踪进程、域名、分流命中与带宽占比")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            // Morphing mode selector
            HStack(spacing: 2) {
                ForEach(ActivityMode.allCases) { m in
                    let sel = mode == m
                    Button {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.74)) { mode = m }
                    } label: {
                        Text(m.rawValue)
                            .font(.system(size: 12, weight: sel ? .bold : .medium))
                            .foregroundStyle(sel ? .primary : .secondary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6.5)
                            .background {
                                if sel {
                                    Capsule()
                                        .fill(scheme == .dark ? Color.black.opacity(0.45) : Color.black.opacity(0.085))
                                        .matchedGeometryEffect(id: "act_tab", in: tabNS)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .nativeLiquidGlass(in: Capsule())

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(.secondary)
                TextField(mode == .logs ? "筛选日志…" : "域名 / 进程 / 策略…", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .frame(width: 165)
                if !searchText.isEmpty {
                    Button { searchText = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .nativeLiquidGlass(in: Capsule())

            if mode == .logs {
                HStack(spacing: 4) {
                    ForEach(["ALL", "INFO", "WARN", "ERR"], id: \.self) { lvl in
                        let sel = logLevelFilter == lvl
                        Button(lvl) { logLevelFilter = lvl }
                            .buttonStyle(.plain)
                            .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(sel ? .white : .secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(sel ? BrandColors.accentBlue : BrandColors.pill(scheme)))
                    }
                }
                Button("清空") { state.clearLogs() }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(BrandColors.accentRed)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                    .background(BrandColors.accentRed.opacity(0.14), in: Capsule())
            } else if mode == .active && !state.activeConnections.isEmpty {
                Button("断开全部") { state.closeAllConnections() }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(BrandColors.accentRed)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(BrandColors.accentRed.opacity(0.14), in: Capsule())
            }
        }
    }

    private var radarConnectionsStream: some View {
        let rows = displayedConnections
        return Group {
            if rows.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "dot.radiowaves.left.and.right")
                        .font(.system(size: 38, weight: .medium))
                        .foregroundStyle(.tertiary)
                    Text(state.isRunning ? "等待匹配流量" : "尚未启动")
                        .font(.system(size: 16, weight: .bold))
                    Text(state.isRunning ? "应用或终端发起网络请求时将实时呈现在这里" : "点击顶部或概览启动即可实时监测全部请求")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.bottom, 80)
            } else {
                let ceiling = Double(max(1024, rows.map { $0.downloadBytes + $0.uploadBytes }.max() ?? 1024))
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 7) {
                        ForEach(rows) { conn in
                            let isSel = selectedConnectionID == conn.id
                            let share = min(1.0, Double(conn.downloadBytes + conn.uploadBytes) / ceiling)
                            Button {
                                selectedConnectionID = isSel ? nil : conn.id
                            } label: {
                                ZStack(alignment: .leading) {
                                    // Zero-GeometryReader proportional bandwidth heat fill!
                                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                                        .fill(
                                            LinearGradient(
                                                colors: [
                                                    BrandColors.accentBlue.opacity(scheme == .dark ? 0.16 : 0.08),
                                                    BrandColors.accentElectric.opacity(0.02)
                                                ],
                                                startPoint: .leading,
                                                endPoint: .trailing
                                            )
                                        )
                                        .scaleEffect(x: max(0.001, CGFloat(share)), y: 1.0, anchor: .leading)

                                    HStack(spacing: 12) {
                                        ProcessMonogramBadge(processName: conn.process.isEmpty ? conn.host : conn.process)

                                        VStack(alignment: .leading, spacing: 3) {
                                            HStack(spacing: 7) {
                                                Text(conn.displayTarget)
                                                    .font(.system(size: 13, weight: .semibold))
                                                    .foregroundStyle(.primary)
                                                    .lineLimit(1)
                                                Text(conn.network)
                                                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                                    .foregroundStyle(.secondary)
                                                    .padding(.horizontal, 5)
                                                    .padding(.vertical, 1.5)
                                                    .background(BrandColors.pill(scheme), in: RoundedRectangle(cornerRadius: 4))
                                            }
                                            HStack(spacing: 8) {
                                                if !conn.process.isEmpty {
                                                    Text(conn.process)
                                                        .font(.system(size: 11, weight: .semibold))
                                                        .foregroundStyle(.secondary)
                                                }
                                                Text(conn.displayRule)
                                                    .font(.system(size: 11))
                                                    .foregroundStyle(.tertiary)
                                                    .lineLimit(1)
                                            }
                                        }

                                        Spacer()

                                        PolicyTag(policy: conn.primaryPolicy)

                                        VStack(alignment: .trailing, spacing: 2) {
                                            Text("↓ \(Formatters.formatBytes(conn.downloadBytes))")
                                                .font(.system(size: 11.5, weight: .bold, design: .rounded))
                                                .monospacedDigit()
                                                .foregroundStyle(BrandColors.accentBlue)
                                            Text("↑ \(Formatters.formatBytes(conn.uploadBytes))")
                                                .font(.system(size: 10.5, weight: .medium, design: .rounded))
                                                .monospacedDigit()
                                                .foregroundStyle(.secondary)
                                        }
                                        .frame(width: 82, alignment: .trailing)
                                    }
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 10)
                                }
                                .background(
                                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                                        .fill(isSel ? BrandColors.accentBlue.opacity(scheme == .dark ? 0.22 : 0.13) : BrandColors.panelSurface(scheme))
                                )
                                .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 22)
                    .padding(.bottom, 98)
                }
            }
        }
    }

    private func floatingInspectorDrawer(_ conn: ActiveConnection) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                ProcessMonogramBadge(processName: conn.process.isEmpty ? conn.host : conn.process)
                VStack(alignment: .leading, spacing: 1) {
                    Text(conn.process.isEmpty ? "请求详情" : conn.process)
                        .font(.system(size: 14, weight: .bold))
                    Text(conn.isActive ? "活跃 · \(Formatters.formatDuration(since: conn.startDate))" : "已关闭")
                        .font(.system(size: 11))
                        .foregroundStyle(conn.isActive ? BrandColors.accentGreen : .secondary)
                }
                Spacer()
                Button { selectedConnectionID = nil } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 11) {
                    inspectorField("目标地址", conn.displayTarget, mono: true)
                    if !conn.destinationIP.isEmpty {
                        inspectorField("目标 IP", conn.destinationIP, mono: true)
                    }
                    if !conn.processPath.isEmpty {
                        inspectorField("进程路径", conn.processPath, mono: true)
                    }
                    inspectorField("协议", "\(conn.network) · \(conn.connectionType)")
                    inspectorField("源地址", "\(conn.sourceIP):\(conn.sourcePort)", mono: true)
                    inspectorField("命中规则", conn.displayRule)
                    inspectorField("策略链", conn.chains.reversed().joined(separator: " → "))
                    inspectorField("累计流量", "↓ \(Formatters.formatBytes(conn.downloadBytes))  /  ↑ \(Formatters.formatBytes(conn.uploadBytes))")
                }
            }

            // One-click persistent local override rules for this host / process
            let targetHost = conn.host.isEmpty ? conn.destinationIP : conn.host
            let isIPTarget = conn.host.isEmpty
            let primaryProxyGroup = state.proxyGroups.first?.name ?? "Proxy"

            if !targetHost.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("一键加入本地置顶规则（更新订阅不丢失）")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        quickRuleButton("直连", tint: BrandColors.accentGreen) {
                            let r = isIPTarget
                                ? "IP-CIDR,\(targetHost)\(targetHost.contains(":") ? "/128" : "/32"),DIRECT,no-resolve"
                                : "DOMAIN,\(targetHost),DIRECT"
                            state.addOverrideRule(r)
                        }
                        quickRuleButton("走代理", tint: BrandColors.accentBlue) {
                            let r = isIPTarget
                                ? "IP-CIDR,\(targetHost)\(targetHost.contains(":") ? "/128" : "/32"),\(primaryProxyGroup),no-resolve"
                                : "DOMAIN,\(targetHost),\(primaryProxyGroup)"
                            state.addOverrideRule(r)
                        }
                        quickRuleButton("拒绝", tint: BrandColors.accentRed) {
                            let r = isIPTarget
                                ? "IP-CIDR,\(targetHost)\(targetHost.contains(":") ? "/128" : "/32"),REJECT,no-resolve"
                                : "DOMAIN,\(targetHost),REJECT"
                            state.addOverrideRule(r)
                        }
                    }
                    if !conn.process.isEmpty {
                        Button {
                            state.addOverrideRule("PROCESS-NAME,\(conn.process),DIRECT")
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "app.badge.checkmark")
                                    .font(.system(size: 10.5, weight: .bold))
                                Text("进程「\(conn.process)」始终直连")
                                    .font(.system(size: 11, weight: .semibold))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(BrandColors.accentGreen)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6.5)
                            .background(BrandColors.accentGreen.opacity(0.13), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            HStack(spacing: 8) {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(conn.host.isEmpty ? conn.destinationIP : conn.host, forType: .string)
                    state.showToast("已复制目标域名")
                } label: {
                    Label("复制域名", systemImage: "doc.on.doc")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(BrandColors.pill(scheme), in: Capsule())
                }
                .buttonStyle(.plain)

                if conn.isActive {
                    Button {
                        state.closeConnection(conn.id)
                        selectedConnectionID = nil
                    } label: {
                        Label("断开", systemImage: "xmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(BrandColors.accentRed)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(BrandColors.accentRed.opacity(0.16), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(18)
        .frame(width: 316)
        .nativeLiquidGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .shadow(color: Color.black.opacity(0.28), radius: 24, y: 10)
    }

    private func quickRuleButton(_ title: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: .bold))
                .foregroundStyle(tint)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6.5)
                .background(tint.opacity(0.14), in: Capsule())
        }
        .buttonStyle(TactileScaleButtonStyle(scale: 0.94))
    }

    private func inspectorField(_ title: String, _ value: String, mono: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2.5) {
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 12, weight: .medium, design: mono ? .monospaced : .default))
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .background(BrandColors.panelRecessed(scheme), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    private var logsStream: some View {
        let logRows = filteredLogs
        return Group {
            if logRows.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "terminal").font(.system(size: 32)).foregroundStyle(.tertiary)
                    Text("暂无日志").font(.system(size: 15, weight: .bold))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.bottom, 80)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 5) {
                        ForEach(logRows) { entry in
                            HStack(alignment: .top, spacing: 9) {
                                Text(entry.timestamp)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.tertiary)
                                Text(entry.level.prefix(4))
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .foregroundStyle(logTint(entry.level))
                                    .frame(width: 34, alignment: .leading)
                                Text(entry.payload)
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(.horizontal, 13)
                            .padding(.vertical, 7)
                            .background(BrandColors.panelSurface(scheme), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }
                    .padding(.horizontal, 22)
                    .padding(.bottom, 98)
                }
            }
        }
    }

    private func logTint(_ level: String) -> Color {
        if level.contains("ERR") { return BrandColors.accentRed }
        if level.contains("WARN") { return BrandColors.accentOrange }
        return BrandColors.accentBlue
    }
}
