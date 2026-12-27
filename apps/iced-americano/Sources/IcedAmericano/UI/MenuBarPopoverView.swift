import IcedAmericanoCore
import Observation
import SwiftUI

@MainActor
@Observable
final class MenuBarFlyoutModel {
    var activeGroupName: String? = nil
}

/// High-density native macOS 27 translucent Menu Bar command panel inspired by Surge's clarity
/// combined with native Liquid Glass aesthetics and a cascading left-side node picker panel.
struct MenuBarPopoverView: View {
    @Bindable var state: AppState
    @Bindable var flyout: MenuBarFlyoutModel
    let onSelectGroupForFlyout: (String?) -> Void
    let onOpenDashboard: () -> Void
    let onQuit: () -> Void

    @Environment(\.colorScheme) private var scheme
    @State private var hoveredGroup: String?
    @Namespace private var modeNS

    private var policyScrollHeight: CGFloat {
        let count = state.proxyGroups.count
        if count == 0 { return 68 }
        // 28pt per compact row; show up to ~13 rows cleanly without clipping, smoothly scrollable for all 21+ groups
        let ideal = CGFloat(count) * 28.0 + 4.0
        let maxCap: CGFloat = state.isRunning ? 290 : 370
        return min(max(ideal, 56), maxCap)
    }

    private var topTrafficItems: [(name: String, bytes: Int64)] {
        guard state.isRunning else { return [] }
        var agg: [String: Int64] = [:]
        for c in state.activeConnections {
            let key: String = {
                if !c.process.isEmpty { return c.process }
                if !c.host.isEmpty { return c.host }
                return c.destinationIP.isEmpty ? "Unknown" : c.destinationIP
            }()
            agg[key, default: 0] += c.downloadBytes + c.uploadBytes
        }
        return agg
            .sorted { $0.value > $1.value }
            .prefix(4)
            .map { (name: $0.key, bytes: $0.value) }
    }

    var body: some View {
        VStack(spacing: 0) {
            // 1. Compact Header (Brand + clean single-chevron Profile Menu + Start/Stop)
            headerBar
                .padding(.horizontal, 12)
                .padding(.top, 11)
                .padding(.bottom, 8)

            // 2. Compact Outbound Mode Pill
            outboundModeBar
                .padding(.horizontal, 12)
                .padding(.bottom, 8)

            Divider().opacity(0.32)

            // 3. Surge-grade High-Density Policy Group List (ALL groups cleanly visible & scrollable!)
            policyListSection
                .padding(.vertical, 6)

            // 4. Live Speed + Top Active Clients / Hosts (when running)
            if state.isRunning {
                Divider().opacity(0.32)
                liveTelemetrySection
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
            }

            Divider().opacity(0.32)

            // 5. Compact Dual-Mode Toggles (System Proxy & Enhanced Mode)
            dualModeRow
                .padding(.horizontal, 10)
                .padding(.top, 7)
                .padding(.bottom, 5)

            // 5.5 Update Banner (only rendered when a newer release exists)
            MenuBarUpdateBanner(updater: state.updater)
                .padding(.horizontal, 10)

            // 6. Sleek Action Footer
            footerBar
                .padding(.horizontal, 10)
                .padding(.bottom, 9)
        }
        .frame(width: 318)
        .background(Color.clear)
    }

    // MARK: - 1. Header Bar

    private var headerBar: some View {
        HStack(spacing: 9) {
            AppIconBadge(size: 30)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text("冰美式")
                        .font(.system(size: 13.5, weight: .bold, design: .rounded))
                    Circle()
                        .fill(state.isRunning ? BrandColors.accentGreen : BrandColors.accentCoffee)
                        .frame(width: 6.5, height: 6.5)
                    if state.isRunning {
                        Text(verbatim: ":\(state.effectiveMixedPort)")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }

                // Single clean chevron (borderlessButton Menu renders native chevron automatically)
                Menu {
                    ForEach(state.profiles) { p in
                        Button { state.selectProfile(p.id) } label: {
                            if p.id == state.activeProfile.id {
                                Label(p.name, systemImage: "checkmark")
                            } else {
                                Text(p.name)
                            }
                        }
                    }
                } label: {
                    Text(state.activeProfile.name)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }

            Spacer(minLength: 4)

            Button { state.toggleStartStop() } label: {
                HStack(spacing: 4.5) {
                    if state.runState == .starting || state.runState == .stopping {
                        ProgressView().controlSize(.mini).scaleEffect(0.72)
                    } else {
                        Image(systemName: state.isRunning ? "stop.fill" : "bolt.fill")
                            .font(.system(size: 9.5, weight: .bold))
                    }
                    Text(state.isRunning ? "停止" : "启动")
                        .font(.system(size: 11.5, weight: .bold))
                }
                .foregroundStyle(state.isRunning ? BrandColors.accentRed : .white)
                .padding(.horizontal, 12)
                .padding(.vertical, 5.5)
                .background(
                    Capsule().fill(
                        state.isRunning
                            ? BrandColors.accentRed.opacity(scheme == .dark ? 0.22 : 0.14)
                            : BrandColors.accentGreenFill
                    )
                )
            }
            .buttonStyle(TactileScaleButtonStyle(scale: 0.93))
            .disabled(state.runState == .starting || state.runState == .stopping)
        }
    }

    // MARK: - 2. Outbound Mode Bar

    private var outboundModeBar: some View {
        HStack(spacing: 2) {
            ForEach(OutboundMode.allCases) { mode in
                let sel = state.settings.outboundMode == mode
                Button {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.78)) {
                        state.setOutboundMode(mode)
                    }
                } label: {
                    Text(mode.label)
                        .font(.system(size: 11.5, weight: sel ? .semibold : .medium))
                        .foregroundStyle(sel ? .primary : .secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background {
                            if sel {
                                Capsule()
                                    .fill(scheme == .dark ? Color.white.opacity(0.18) : Color.white.opacity(0.92))
                                    .shadow(color: Color.black.opacity(0.08), radius: 3, y: 1)
                                    .matchedGeometryEffect(id: "pop_mode", in: modeNS)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2.5)
        .background(
            Capsule().fill(scheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.065))
        )
    }

    // MARK: - 3. High-Density Policy Group List

    private var policyListSection: some View {
        VStack(spacing: 2) {
            HStack {
                Text("策略组 (\(state.proxyGroups.count))")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if state.isRunning {
                    Button { state.testAllGroupsDelay() } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "bolt.fill").font(.system(size: 9, weight: .bold))
                            Text("全部测速").font(.system(size: 10.5, weight: .semibold))
                        }
                        .foregroundStyle(BrandColors.accentBlue)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 2)

            if state.proxyGroups.isEmpty {
                Text("尚未导入策略组")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 54)
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(spacing: 1) {
                        ForEach(state.proxyGroups) { group in
                            let isActive = flyout.activeGroupName == group.name
                            let isHovered = hoveredGroup == group.name

                            Button {
                                onSelectGroupForFlyout(isActive ? nil : group.name)
                            } label: {
                                HStack(spacing: 8) {
                                    Text(group.name)
                                        .font(.system(size: 12.5, weight: isActive ? .semibold : .medium))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)

                                    Spacer(minLength: 6)

                                    Text(group.now.isEmpty ? "未选择" : group.now)
                                        .font(.system(size: 11.5, weight: isActive ? .medium : .regular))
                                        .foregroundStyle(isActive ? BrandColors.accentGreen : .secondary)
                                        .lineLimit(1)
                                        .truncationMode(.tail)

                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 9.5, weight: .bold))
                                        .foregroundStyle(isActive ? BrandColors.accentGreen : Color.secondary.opacity(0.55))
                                }
                                .padding(.horizontal, 10)
                                .frame(height: 27)
                                .background(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(
                                            isActive
                                                ? BrandColors.controlActive(scheme)
                                                : (isHovered ? (scheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.05)) : Color.clear)
                                        )
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .onHover { hovering in
                                if hovering {
                                    hoveredGroup = group.name
                                    // If the side flyout is already open, seamlessly cascade to hovered group (just like Surge!)
                                    if flyout.activeGroupName != nil && flyout.activeGroupName != group.name {
                                        onSelectGroupForFlyout(group.name)
                                    }
                                } else if hoveredGroup == group.name {
                                    hoveredGroup = nil
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 6)
                }
                .frame(height: policyScrollHeight)
            }
        }
    }

    // MARK: - 4. Live Speed & Top Active Clients / Hosts

    private var liveTelemetrySection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    Circle().fill(BrandColors.accentGreen).frame(width: 5.5, height: 5.5)
                    Text("↓ \(Formatters.formatSpeed(state.currentTraffic.downBytesPerSec))")
                        .font(.system(size: 11.5, weight: .bold, design: .rounded))
                        .monospacedDigit()
                }
                HStack(spacing: 4) {
                    Circle().fill(BrandColors.accentOrange).frame(width: 5.5, height: 5.5)
                    Text("↑ \(Formatters.formatSpeed(state.currentTraffic.upBytesPerSec))")
                        .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let ms = state.diagnostics.cloudflareLatencyMs, ms > 0 {
                    PopoverLatencyBadge(delayMs: ms)
                } else {
                    Button {
                        state.runDiagnostics()
                    } label: {
                        Text(state.diagnostics.isRunning ? "探测中…" : "连通性")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(BrandColors.pill(scheme), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }

            let items = topTrafficItems
            if !items.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text(state.settings.processMatchEnabled ? "活跃应用" : "活跃连接")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.tertiary)
                    ForEach(items, id: \.name) { item in
                        HStack(spacing: 7) {
                            Text(String(item.name.prefix(1)).uppercased())
                                .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                                .foregroundStyle(.primary.opacity(0.80))
                                .frame(width: 17, height: 17)
                                .background(BrandColors.panelRecessed(scheme), in: RoundedRectangle(cornerRadius: 4.5, style: .continuous))
                            Text(item.name)
                                .font(.system(size: 11.5, weight: .medium))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 6)
                            Text(Formatters.formatBytes(item.bytes))
                                .font(.system(size: 11, weight: .medium, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        .frame(height: 19)
                    }
                }
            }
        }
    }

    // MARK: - 5. Dual Mode Row

    private var dualModeRow: some View {
        HStack(spacing: 6) {
            compactModeChip(
                title: "系统代理",
                subtitle: ":\(String(state.effectiveMixedPort))",
                isOn: state.settings.systemProxyEnabled,
                tint: BrandColors.accentBlue
            ) {
                state.setSystemProxyEnabled(!state.settings.systemProxyEnabled)
            }

            compactModeChip(
                title: "增强模式",
                subtitle: state.settings.enhancedModeEnabled ? "TUN" : "关闭",
                isOn: state.settings.enhancedModeEnabled,
                tint: BrandColors.accentGreen
            ) {
                state.setEnhancedModeEnabled(!state.settings.enhancedModeEnabled)
            }
        }
    }

    private func compactModeChip(title: String, subtitle: String, isOn: Bool, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(isOn ? tint : Color.secondary.opacity(0.55))
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.primary)
                Spacer(minLength: 2)
                Text(subtitle)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(isOn ? tint : .secondary)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6.5)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isOn ? tint.opacity(scheme == .dark ? 0.18 : 0.11) : (scheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.045)))
            )
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(TactileScaleButtonStyle(scale: 0.96))
    }

    // MARK: - 6. Action Footer

    private var footerBar: some View {
        HStack(spacing: 4) {
            footerBtn("terminal", "终端") { state.copyTerminalProxyCommand() }
            footerBtn("arrow.clockwise", "清 DNS") { state.flushDnsCache() }
            footerBtn("macwindow", "主界面") { onOpenDashboard() }
            footerBtn("power", "退出", tint: BrandColors.accentRed) { onQuit() }
        }
    }

    private func footerBtn(_ icon: String, _ title: String, tint: Color = .primary, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 10.5, weight: .semibold))
                Text(title).font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(tint)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(scheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.045))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(TactileScaleButtonStyle(scale: 0.94))
    }
}

// MARK: - Left Cascading Liquid Glass Node Picker Panel (Surge-Grade Scannability!)

struct PolicyFlyoutPanelView: View {
    @Bindable var state: AppState
    @Bindable var flyout: MenuBarFlyoutModel
    let onCloseFlyout: () -> Void

    @Environment(\.colorScheme) private var scheme
    @State private var hoveredNode: String?

    private var currentGroup: ProxyGroupUI? {
        guard let name = flyout.activeGroupName else { return nil }
        return state.proxyGroups.first(where: { $0.name == name })
    }

    var body: some View {
        VStack(spacing: 0) {
            if let group = currentGroup {
                // Top Benchmark & Group Title Bar
                HStack(spacing: 8) {
                    Text(group.name)
                        .font(.system(size: 12.5, weight: .bold, design: .rounded))
                        .lineLimit(1)

                    Text("\(group.all.count)")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(BrandColors.pill(scheme), in: Capsule())

                    Spacer()

                    Button {
                        state.testGroupDelay(group.name)
                    } label: {
                        HStack(spacing: 4) {
                            if group.isTesting {
                                ProgressView().controlSize(.mini).scaleEffect(0.65)
                            } else {
                                Image(systemName: "bolt.fill").font(.system(size: 9.5, weight: .bold))
                            }
                            Text(group.isTesting ? "测速中" : "测速")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(BrandColors.accentBlue)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(BrandColors.accentBlue.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(TactileScaleButtonStyle(scale: 0.93))
                    .disabled(!state.isRunning || group.isTesting)

                    Button { onCloseFlyout() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 22, height: 22)
                            .background(BrandColors.pill(scheme), in: Circle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)

                Divider().opacity(0.32)

                // Flat LazyVStack of full-width node rows with Surge-style colored latency pills
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(spacing: 1) {
                        ForEach(Array(group.all.enumerated()), id: \.offset) { _, node in
                            let isSel = node == group.now
                            let isHov = hoveredNode == node
                            let delayMs = state.proxyNodes[node]?.delayMs

                            HStack(spacing: 6) {
                                // Fixed checkmark gutter (14pt) for laser-straight alignment
                                Image(systemName: "checkmark")
                                    .font(.system(size: 10.5, weight: .bold))
                                    .foregroundStyle(isSel ? BrandColors.accentBlue : .clear)
                                    .frame(width: 14)

                                Text(node)
                                    .font(.system(size: 12.5, weight: isSel ? .semibold : .regular))
                                    .foregroundStyle(isSel ? BrandColors.accentBlue : .primary)
                                    .lineLimit(1)
                                    .truncationMode(.tail)

                                Spacer(minLength: 8)

                                PopoverLatencyBadge(delayMs: delayMs) {
                                    state.testSingleProxy(node)
                                }
                            }
                            .padding(.horizontal, 8)
                            .frame(height: 27)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(
                                        isSel
                                            ? BrandColors.accentBlue.opacity(scheme == .dark ? 0.18 : 0.10)
                                            : (isHov ? (scheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.055)) : Color.clear)
                                    )
                            )
                            .contentShape(Rectangle())
                            .onTapGesture {
                                state.selectProxy(groupName: group.name, proxyName: node)
                            }
                            .onHover { hovering in
                                if hovering { hoveredNode = node }
                                else if hoveredNode == node { hoveredNode = nil }
                            }
                        }
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 6)
                }
            }
        }
        .frame(width: 316)
    }
}

/// High-contrast Surge-inspired compact latency badge (vivid green / amber / crimson red pills).
private struct PopoverLatencyBadge: View {
    let delayMs: Int?
    var onTap: (() -> Void)? = nil
    @Environment(\.colorScheme) private var scheme

    private var badgeText: String {
        guard let ms = delayMs else { return "--" }
        if ms <= 0 { return "超时" }
        return "\(ms) ms"
    }

    private var badgeFill: Color {
        guard let ms = delayMs else {
            return scheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.065)
        }
        if ms <= 0 { return BrandColors.accentRed }
        if ms < 160 { return BrandColors.accentGreenFill }
        if ms < 350 { return BrandColors.accentOrange }
        return BrandColors.accentRed
    }

    private var badgeForeground: Color {
        delayMs == nil ? .secondary : .white
    }

    var body: some View {
        let label = Text(badgeText)
            .font(.system(size: 10.5, weight: .bold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(badgeForeground)
            .frame(minWidth: 48)
            .padding(.horizontal, 5)
            .padding(.vertical, 2.5)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(badgeFill))

        if let onTap {
            Button(action: onTap) { label }
                .buttonStyle(.plain)
        } else {
            label
        }
    }
}

private struct MenuBarUpdateBanner: View {
    @ObservedObject var updater: MacToolsUpdater

    var body: some View {
        if let rel = updater.status.availableRelease {
            Button {
                updater.presentUpdateWindow()
            } label: {
                HStack(spacing: 6) {
                    Circle()
                        .fill(BrandColors.accentGreen)
                        .frame(width: 6, height: 6)
                    Text("发现新版本 v\(rel.version)")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(BrandColors.accentGreen)
                    Spacer()
                    Text("一键更新")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(BrandColors.accentGreen)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5.5)
                .background(BrandColors.accentGreen.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(TactileScaleButtonStyle(scale: 0.96))
            .padding(.bottom, 5)
        }
    }
}
