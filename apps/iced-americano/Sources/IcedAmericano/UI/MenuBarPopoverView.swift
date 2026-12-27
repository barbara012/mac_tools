import IcedAmericanoCore
import Observation
import SwiftUI

@MainActor
@Observable
final class MenuBarFlyoutModel {
    var activeGroupName: String? = nil
}

/// High-legibility solid-card macOS Menu Bar command panel aligned with the mac_tools unified design system:
/// - Light Mode (aligned with LunaCal): opaque #F3F4F5 canvas + pure #FFFFFF cards + 0.5pt hairline
/// - Dark Mode (aligned with CleanLens): opaque #18181A charcoal canvas + #212124 cards + 0.5pt hairline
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
        if count == 0 { return 64 }
        let ideal = CGFloat(count) * 29.0 + 4.0
        let maxCap: CGFloat = state.isRunning ? 276 : 350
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
        VStack(spacing: 9) {
            // 1. Compact Header on Opaque Canvas
            headerBar
                .padding(.horizontal, 2)

            // 2. Crisp Outbound Mode Segmented Bar
            outboundModeBar

            // 3. Sculpted Policy Group Card (Zero Background Bleed!)
            policyListCard

            // 4. Live Speed + Top Active Clients Card (when running)
            if state.isRunning {
                liveTelemetryCard
            }

            // 5. Dual-Mode Toggle Cards (System Proxy & Enhanced Mode)
            dualModeRow

            // 5.5 Update Banner (only rendered when a newer release exists)
            MenuBarUpdateBanner(updater: state.updater)

            // 6. Sleek Action Footer
            footerBar
        }
        .padding(.horizontal, 12)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .frame(width: 326)
        .background(BrandColors.baseCanvas(scheme).ignoresSafeArea())
    }

    // MARK: - 1. Header Bar

    private var headerBar: some View {
        HStack(spacing: 9) {
            AppIconBadge(size: 30)

            VStack(alignment: .leading, spacing: 1.5) {
                HStack(spacing: 5) {
                    Text("冰美式")
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundStyle(.primary)
                    Circle()
                        .fill(state.isRunning ? BrandColors.accentGreen : BrandColors.accentCoffee)
                        .frame(width: 6.5, height: 6.5)
                    if state.isRunning {
                        Text(verbatim: ":\(state.effectiveMixedPort)")
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }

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
                .foregroundStyle(state.isRunning ? BrandColors.accentRedText(scheme) : .white)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(
                    Capsule().fill(
                        state.isRunning
                            ? BrandColors.accentRed.opacity(scheme == .dark ? 0.20 : 0.12)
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
                        .padding(.vertical, 5.5)
                        .background {
                            if sel {
                                Capsule()
                                    .fill(scheme == .dark ? Color.white.opacity(0.15) : Color.white)
                                    .shadow(
                                        color: Color.black.opacity(scheme == .dark ? 0.22 : 0.07),
                                        radius: 2,
                                        y: 1
                                    )
                                    .matchedGeometryEffect(id: "pop_mode", in: modeNS)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(
            Capsule().fill(scheme == .dark ? Color.white.opacity(0.065) : Color.black.opacity(0.055))
        )
    }

    // MARK: - 3. Sculpted Policy Group Card

    private var policyListCard: some View {
        VStack(spacing: 0) {
            HStack {
                Text("策略组 (\(state.proxyGroups.count))")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if state.isRunning {
                    Button { state.testAllGroupsDelay() } label: {
                        HStack(spacing: 3.5) {
                            Image(systemName: "bolt.fill").font(.system(size: 9, weight: .bold))
                            Text("全部测速").font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(BrandColors.accentGreenText(scheme))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(
                            Capsule().fill(BrandColors.accentGreen.opacity(scheme == .dark ? 0.14 : 0.11))
                        )
                    }
                    .buttonStyle(TactileScaleButtonStyle(scale: 0.94))
                }
            }
            .padding(.horizontal, 11)
            .padding(.top, 9)
            .padding(.bottom, 7)

            Rectangle()
                .fill(BrandColors.hairline(scheme))
                .frame(height: 0.5)
                .padding(.horizontal, 10)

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
                                        .font(.system(size: 11.5, weight: isActive ? .semibold : .regular))
                                        .foregroundStyle(isActive ? BrandColors.accentGreenText(scheme) : .secondary)
                                        .lineLimit(1)
                                        .truncationMode(.tail)

                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 9.5, weight: .bold))
                                        .foregroundStyle(isActive ? BrandColors.accentGreenText(scheme) : Color.secondary.opacity(0.55))
                                }
                                .padding(.horizontal, 9)
                                .frame(height: 28)
                                .background(
                                    RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                                        .fill(
                                            isActive
                                                ? BrandColors.controlActive(scheme)
                                                : (isHovered ? (scheme == .dark ? Color.white.opacity(0.075) : Color.black.opacity(0.048)) : Color.clear)
                                        )
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .onHover { hovering in
                                if hovering {
                                    hoveredGroup = group.name
                                    if flyout.activeGroupName != nil && flyout.activeGroupName != group.name {
                                        onSelectGroupForFlyout(group.name)
                                    }
                                } else if hoveredGroup == group.name {
                                    hoveredGroup = nil
                                }
                            }
                        }
                    }
                    .padding(5)
                }
                .frame(height: policyScrollHeight)
            }
        }
        .spatialPanel(cornerRadius: 13)
    }

    // MARK: - 4. Live Speed & Top Active Clients Card

    private var liveTelemetryCard: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 10) {
                HStack(spacing: 5) {
                    Circle().fill(BrandColors.accentGreen).frame(width: 6, height: 6)
                    Text("↓ \(Formatters.formatSpeed(state.currentTraffic.downBytesPerSec))")
                        .font(.system(size: 11.5, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                }
                HStack(spacing: 5) {
                    Circle().fill(BrandColors.accentOrange).frame(width: 6, height: 6)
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
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(BrandColors.panelRecessed(scheme), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }

            let items = topTrafficItems
            if !items.isEmpty {
                Rectangle()
                    .fill(BrandColors.hairline(scheme))
                    .frame(height: 0.5)

                VStack(alignment: .leading, spacing: 4) {
                    Text(state.settings.processMatchEnabled ? "活跃应用" : "活跃连接")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.tertiary)
                    ForEach(items, id: \.name) { item in
                        HStack(spacing: 7) {
                            Text(String(item.name.prefix(1)).uppercased())
                                .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                                .foregroundStyle(.primary.opacity(0.80))
                                .frame(width: 18, height: 18)
                                .background(BrandColors.panelRecessed(scheme), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                            Text(item.name)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 6)
                            Text(Formatters.formatBytes(item.bytes))
                                .font(.system(size: 11, weight: .medium, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        .frame(height: 20)
                    }
                }
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .spatialPanel(cornerRadius: 13)
    }

    // MARK: - 5. Dual Mode Row

    private var dualModeRow: some View {
        HStack(spacing: 7) {
            compactModeChip(
                title: "系统代理",
                subtitle: ":\(String(state.effectiveMixedPort))",
                isOn: state.settings.systemProxyEnabled
            ) {
                state.setSystemProxyEnabled(!state.settings.systemProxyEnabled)
            }

            compactModeChip(
                title: "增强模式",
                subtitle: state.settings.enhancedModeEnabled ? "TUN" : "关闭",
                isOn: state.settings.enhancedModeEnabled
            ) {
                state.setEnhancedModeEnabled(!state.settings.enhancedModeEnabled)
            }
        }
    }

    private func compactModeChip(title: String, subtitle: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        let activeTint = BrandColors.accentGreenText(scheme)
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        return Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(isOn ? BrandColors.accentGreen : Color.secondary.opacity(0.45))
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.primary)
                Spacer(minLength: 2)
                Text(subtitle)
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(isOn ? activeTint : .secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                ZStack {
                    shape.fill(BrandColors.panelSurface(scheme))
                    if isOn {
                        shape.fill(BrandColors.accentGreen.opacity(scheme == .dark ? 0.13 : 0.08))
                    }
                }
            )
            .overlay(
                shape.strokeBorder(
                    isOn
                        ? BrandColors.accentGreen.opacity(scheme == .dark ? 0.28 : 0.30)
                        : BrandColors.hairline(scheme),
                    lineWidth: 0.5
                )
            )
            .contentShape(shape)
        }
        .buttonStyle(TactileScaleButtonStyle(scale: 0.96))
    }

    // MARK: - 6. Action Footer

    private var footerBar: some View {
        HStack(spacing: 6) {
            footerBtn("terminal", "终端") { state.copyTerminalProxyCommand() }
            footerBtn("arrow.clockwise", "清 DNS") { state.flushDnsCache() }
            footerBtn("macwindow", "主界面") { onOpenDashboard() }
            footerBtn("power", "退出", tint: BrandColors.accentRedText(scheme)) { onQuit() }
        }
    }

    private func footerBtn(_ icon: String, _ title: String, tint: Color = .primary, action: @escaping () -> Void) -> some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        return Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 10.5, weight: .semibold))
                Text(title).font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(tint)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .background(shape.fill(BrandColors.panelSurface(scheme)))
            .overlay(shape.strokeBorder(BrandColors.hairline(scheme), lineWidth: 0.5))
            .contentShape(shape)
        }
        .buttonStyle(TactileScaleButtonStyle(scale: 0.95))
    }
}

// MARK: - Left Cascading Solid-Card Node Picker Panel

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
        VStack(spacing: 8) {
            if let group = currentGroup {
                // Header
                HStack(spacing: 8) {
                    Text(group.name)
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Text("\(group.all.count)")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 2)
                        .background(BrandColors.panelRecessed(scheme), in: Capsule())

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
                        .foregroundStyle(BrandColors.accentGreenText(scheme))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(
                            BrandColors.accentGreen.opacity(scheme == .dark ? 0.15 : 0.12),
                            in: Capsule()
                        )
                    }
                    .buttonStyle(TactileScaleButtonStyle(scale: 0.93))
                    .disabled(!state.isRunning || group.isTesting)

                    Button { onCloseFlyout() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 22, height: 22)
                            .background(BrandColors.panelRecessed(scheme), in: Circle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 2)

                // Crisp Node List Card
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(spacing: 1) {
                        ForEach(Array(group.all.enumerated()), id: \.offset) { _, node in
                            let isSel = node == group.now
                            let isHov = hoveredNode == node
                            let delayMs = state.proxyNodes[node]?.delayMs

                            HStack(spacing: 6) {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 10.5, weight: .bold))
                                    .foregroundStyle(isSel ? BrandColors.accentGreenText(scheme) : .clear)
                                    .frame(width: 14)

                                Text(node)
                                    .font(.system(size: 12.5, weight: isSel ? .semibold : .regular))
                                    .foregroundStyle(isSel ? BrandColors.accentGreenText(scheme) : .primary)
                                    .lineLimit(1)
                                    .truncationMode(.tail)

                                Spacer(minLength: 8)

                                PopoverLatencyBadge(delayMs: delayMs) {
                                    state.testSingleProxy(node)
                                }
                            }
                            .padding(.horizontal, 8)
                            .frame(height: 28)
                            .background(
                                RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                                    .fill(
                                        isSel
                                            ? BrandColors.accentGreen.opacity(scheme == .dark ? 0.16 : 0.10)
                                            : (isHov ? (scheme == .dark ? Color.white.opacity(0.075) : Color.black.opacity(0.048)) : Color.clear)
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
                    .padding(5)
                }
                .spatialPanel(cornerRadius: 12)
            }
        }
        .padding(10)
        .frame(width: 316)
        .frame(maxHeight: .infinity)
        .background(BrandColors.baseCanvas(scheme))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(BrandColors.hairline(scheme), lineWidth: 0.5)
        )
    }
}

/// High-contrast compact latency badge.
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
            return BrandColors.panelRecessed(scheme)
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
            .background(RoundedRectangle(cornerRadius: 5.5, style: .continuous).fill(badgeFill))

        if let onTap {
            Button(action: onTap) { label }
                .buttonStyle(.plain)
        } else {
            label
        }
    }
}

private struct MenuBarUpdateBanner: View {
    @Environment(\.colorScheme) private var scheme
    @ObservedObject var updater: MacToolsUpdater

    var body: some View {
        if let rel = updater.status.availableRelease {
            let tintText = BrandColors.accentGreenText(scheme)
            let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
            Button {
                updater.presentUpdateWindow()
            } label: {
                HStack(spacing: 6) {
                    Circle()
                        .fill(BrandColors.accentGreen)
                        .frame(width: 6, height: 6)
                    Text("发现新版本 v\(rel.version)")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(tintText)
                    Spacer()
                    Text("一键更新")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(BrandColors.accentGreenFill))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    ZStack {
                        shape.fill(BrandColors.panelSurface(scheme))
                        shape.fill(BrandColors.accentGreen.opacity(scheme == .dark ? 0.14 : 0.08))
                    }
                )
                .overlay(
                    shape.strokeBorder(
                        BrandColors.accentGreen.opacity(scheme == .dark ? 0.28 : 0.30),
                        lineWidth: 0.5
                    )
                )
            }
            .buttonStyle(TactileScaleButtonStyle(scale: 0.97))
        }
    }
}
