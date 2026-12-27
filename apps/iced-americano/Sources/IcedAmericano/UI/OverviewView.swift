import IcedAmericanoCore
import SwiftUI

struct OverviewView: View {
    @Bindable var state: AppState
    var isActiveTab: Bool = true
    let onOpenPolicies: () -> Void
    let onOpenActivity: () -> Void
    let onOpenProfiles: () -> Void
    let onOpenTools: () -> Void

    @Environment(\.colorScheme) private var scheme
    @State private var ignitionProgress: CGFloat = 0

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 14) {
                if let err = state.statusError {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(BrandColors.accentRed)
                        Text(err)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(BrandColors.accentRed)
                        Spacer()
                        Button("忽略") { state.statusError = nil }
                            .buttonStyle(.plain)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(BrandColors.accentRed.opacity(0.14), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                }

                if state.helperStatus.installed && state.helperNeedsUpdate {
                    HStack(spacing: 10) {
                        Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                            .foregroundStyle(BrandColors.accentOrange)
                        Text("检测到新版增强模式内核 / 助手组件，点击一键同步升级")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(BrandColors.accentOrange)
                        Spacer()
                        Button(state.isUpgradingHelper ? "正在同步…" : "立即同步") {
                            Task {
                                do {
                                    try await state.upgradeEnhancedHelper()
                                } catch {
                                    state.showToast(error.localizedDescription)
                                }
                            }
                        }
                        .buttonStyle(TactileScaleButtonStyle(scale: 0.94))
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(BrandColors.accentOrange, in: Capsule())
                        .disabled(state.isUpgradingHelper)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(BrandColors.accentOrange.opacity(0.14), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                }

                // 1. Centerpiece Living Telemetry Horizon
                telemetryHorizonStage

                // 2. Strictly Equal-Height 3-Column Spatial Bento Deck
                HStack(alignment: .top, spacing: 14) {
                    dualModeReactorColumn
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    activeExitStageColumn
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    worldPulseColumn
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
                .fixedSize(horizontal: false, vertical: true)

                // 3. Bottom Slim Live-Stream / Quick-Workbench Strip (isolated leaf -> 0 parent invalidation!)
                OverviewBottomTelemetryLeaf(
                    state: state,
                    onOpenPolicies: onOpenPolicies,
                    onOpenActivity: onOpenActivity,
                    onOpenProfiles: onOpenProfiles,
                    onOpenTools: onOpenTools
                )
            }
            .padding(.horizontal, 24)
            .padding(.top, 62)   // Cleared cleanly beneath the unclipped top Command Strip
            .padding(.bottom, 92) // Scrolls smoothly under Floating Liquid Glass Dock
        }
    }

    // MARK: - 1. Living Telemetry Horizon Stage

    private var telemetryHorizonStage: some View {
        let activeBlend = state.isRunning ? 1.0 : Double(min(max(ignitionProgress, 0), 1))
        let primaryExit = state.proxyGroups.first?.now ?? "DIRECT"

        return ZStack {
            // Calm matte Pro Dark charcoal card (zero glaring blue gradient wall!)
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(BrandColors.panelSurface(scheme))

            // Whisper-subtle ambient corner wash (emerald green when running, warm espresso when idle)
            RadialGradient(
                colors: [
                    (state.isRunning || activeBlend > 0.3
                        ? BrandColors.accentGreen.opacity(scheme == .dark ? 0.11 * max(activeBlend, 0.35) : 0.08 * activeBlend)
                        : BrandColors.accentCoffee.opacity(scheme == .dark ? 0.07 : 0.05)),
                    .clear
                ],
                center: .topLeading,
                startRadius: 16,
                endRadius: 340
            )

            // Living Telemetry Waveform (Apple Green Download + Warm Amber Upload)
            if activeBlend > 0.04 {
                HorizonWaveformLeaf(state: state, isActiveTab: isActiveTab)
                    .padding(.top, 52)
                    .opacity(state.isRunning ? 0.92 : activeBlend * 0.50)
            }

            VStack(spacing: 0) {
                // Top telemetry header row
                HStack(alignment: .center) {
                    HStack(spacing: 9) {
                        Circle()
                            .fill(state.isRunning ? BrandColors.accentGreen : (activeBlend > 0.35 ? BrandColors.accentGreen : BrandColors.accentCoffee))
                            .frame(width: 7.5, height: 7.5)
                        Text(state.isRunning ? "实时通量" : (activeBlend > 0.5 ? "松手立即启动" : "就绪 · \(state.settings.outboundMode.label)"))
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(.primary)

                        if state.isRunning && state.settings.enhancedModeEnabled {
                            Text("KERNEL TUN")
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .foregroundStyle(BrandColors.accentGreen)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(BrandColors.accentGreen.opacity(0.14), in: Capsule())
                        }
                        if state.isRunning && state.settings.systemProxyEnabled {
                            Text(verbatim: "PROXY :\(state.effectiveMixedPort)")
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(BrandColors.pill(scheme), in: Capsule())
                        }
                    }

                    Spacer()

                    if state.isRunning {
                        HStack(spacing: 12) {
                            HorizonUptimeLeaf(state: state)
                            Button {
                                state.toggleStartStop()
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "stop.fill")
                                        .font(.system(size: 9.5, weight: .bold))
                                    Text("停止")
                                        .font(.system(size: 12, weight: .semibold))
                                }
                                .foregroundStyle(BrandColors.accentRed)
                                .padding(.horizontal, 13)
                                .padding(.vertical, 5.5)
                                .background(BrandColors.accentRed.opacity(0.14), in: Capsule())
                            }
                            .buttonStyle(TactileScaleButtonStyle(scale: 0.92))
                        }
                    } else {
                        Text(verbatim: "\(state.activeProfile.proxyCount) 节点 · \(state.activeProfile.groupCount) 策略组 · \(state.activeProfile.ruleCount) 规则")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(BrandColors.panelRecessed(scheme), in: Capsule())
                    }
                }

                Spacer(minLength: 8)

                if state.isRunning {
                    HorizonLiveMetricsLeaf(state: state)
                } else {
                    HStack(alignment: .center, spacing: 24) {
                        HStack(spacing: 16) {
                            AppIconBadge(size: 52)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("冰美式 · \(primaryExit)")
                                    .font(.system(size: 28, weight: .bold, design: .rounded))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Text(verbatim: "本地混合端口 :\(state.effectiveMixedPort) · 原生 ARM64 并发转发与内核 TUN")
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(.secondary)
                            }
                        }

                        Spacer()

                        SlideToIgniteControl(
                            progress: $ignitionProgress,
                            isStarting: state.runState == .starting
                        ) {
                            state.toggleStartStop()
                        }
                        .frame(width: 300, height: 48)
                    }
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 19)
        }
        .frame(height: state.isRunning ? 224 : 154)
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(BrandColors.hairline(scheme), lineWidth: 0.5)
        )
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .animation(.spring(response: 0.42, dampingFraction: 0.80), value: state.isRunning)
    }

    // MARK: - Column 1: Dual Mode Reactor

    private var dualModeReactorColumn: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text("流量接管")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(verbatim: ":\(state.effectiveMixedPort)")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }

            reactorSwitchTile(
                title: "系统代理",
                caption: state.settings.systemProxyEnabled ? "HTTP & SOCKS5 已接管" : "免密秒开 · 常规应用",
                icon: "network",
                tint: BrandColors.accentBlue,
                isOn: state.settings.systemProxyEnabled
            ) {
                state.setSystemProxyEnabled(!state.settings.systemProxyEnabled)
            }

            reactorSwitchTile(
                title: "增强模式 TUN",
                caption: state.settings.enhancedModeEnabled ? "内核 system 栈全局接管" : (state.helperStatus.installed ? "助手就绪 · 接管终端与全系统" : "首次需 Touch ID 授权助手"),
                icon: "shield.lefthalf.filled",
                tint: BrandColors.accentGreen,
                isOn: state.settings.enhancedModeEnabled
            ) {
                state.setEnhancedModeEnabled(!state.settings.enhancedModeEnabled)
            }

            Spacer(minLength: 0)

            HStack(spacing: 8) {
                Button {
                    state.copyTerminalProxyCommand()
                } label: {
                    Label("终端代理", systemImage: "terminal")
                        .font(.system(size: 11.5, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(BrandColors.panelRecessed(scheme), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(TactileScaleButtonStyle(scale: 0.95))

                Button {
                    state.flushDnsCache()
                } label: {
                    Label("清 DNS", systemImage: "arrow.clockwise")
                        .font(.system(size: 11.5, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(BrandColors.panelRecessed(scheme), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(TactileScaleButtonStyle(scale: 0.95))
            }
        }
        .padding(16)
        .spatialPanel(cornerRadius: 22)
    }

    private func reactorSwitchTile(
        title: String,
        caption: String,
        icon: String,
        tint: Color,
        isOn: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 11) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(isOn ? tint.opacity(0.18) : BrandColors.pill(scheme))
                        .frame(width: 34, height: 34)
                    Image(systemName: icon)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(isOn ? tint : .secondary)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.primary)
                    Text(caption)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Capsule()
                    .fill(isOn ? tint : BrandColors.pill(scheme))
                    .frame(width: 36, height: 20)
                    .overlay(alignment: isOn ? .trailing : .leading) {
                        Circle()
                            .fill(.white)
                            .frame(width: 14, height: 14)
                            .shadow(color: Color.black.opacity(0.18), radius: 2, y: 1)
                            .padding(3)
                    }
                    .animation(.spring(response: 0.28, dampingFraction: 0.68), value: isOn)
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(isOn ? tint.opacity(scheme == .dark ? 0.14 : 0.085) : BrandColors.panelRecessed(scheme))
            )
        }
        .buttonStyle(TactileScaleButtonStyle(scale: 0.97))
        .hoverLift(scale: 1.012)
    }

    // MARK: - Column 2: Active Exit & Clean Region Quick-Swap

    private func cleanQuickNodes(from all: [String], active: String) -> [String] {
        let noiseKeywords = ["traffic", "expire", "剩余", "到期", "重置", "官网", "订阅", "套餐", "过期"]
        let clean = all.filter { node in
            if node == active { return true }
            let low = node.lowercased()
            return !noiseKeywords.contains { low.contains($0) }
        }
        return Array((clean.isEmpty ? all : clean).prefix(6))
    }

    private var activeExitStageColumn: some View {
        VStack(alignment: .leading, spacing: 11) {
            if let primary = state.proxyGroups.first {
                HStack {
                    Text(primary.name)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        state.testGroupDelay(primary.name)
                    } label: {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(BrandColors.accentBlue)
                            .frame(width: 24, height: 24)
                            .background(BrandColors.accentBlue.opacity(0.14), in: Circle())
                    }
                    .buttonStyle(TactileScaleButtonStyle(scale: 0.88))

                    Button("全部") { onOpenPolicies() }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                }

                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("当前出口")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.tertiary)
                        Text(primary.now.isEmpty ? "未选择" : primary.now)
                            .font(.system(size: 19, weight: .bold, design: .rounded))
                            .foregroundStyle(BrandColors.accentBlue)
                            .lineLimit(1)
                    }
                    Spacer()
                    LatencySignalPill(
                        delayMs: state.proxyNodes[primary.now]?.delayMs,
                        isTesting: primary.isTesting
                    )
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(
                    LinearGradient(
                        colors: [
                            BrandColors.accentBlue.opacity(scheme == .dark ? 0.20 : 0.12),
                            BrandColors.accentBlue.opacity(scheme == .dark ? 0.08 : 0.04)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 7), GridItem(.flexible(), spacing: 7)], spacing: 7) {
                    ForEach(cleanQuickNodes(from: primary.all, active: primary.now), id: \.self) { node in
                        let sel = node == primary.now
                        Button {
                            state.selectProxy(groupName: primary.name, proxyName: node)
                        } label: {
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(sel ? BrandColors.accentBlue : Color.clear)
                                    .frame(width: 5.5, height: 5.5)
                                Text(node)
                                    .font(.system(size: 11.5, weight: sel ? .bold : .medium))
                                    .foregroundStyle(sel ? BrandColors.accentBlue : .primary)
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 7.5)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(sel ? BrandColors.accentBlue.opacity(scheme == .dark ? 0.22 : 0.13) : BrandColors.panelRecessed(scheme))
                            )
                        }
                        .buttonStyle(TactileScaleButtonStyle(scale: 0.95))
                    }
                }

                Spacer(minLength: 0)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    Text("尚未导入策略组").font(.system(size: 15, weight: .bold))
                    Text("将 .conf / .yaml 文件直接拖到窗口，或点击导入订阅").font(.system(size: 12)).foregroundStyle(.secondary)
                    Button("导入配置") { onOpenProfiles() }.buttonStyle(.borderedProminent)
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(16)
        .spatialPanel(cornerRadius: 22)
    }

    // MARK: - Column 3: Live World Pulse Equalizer

    private var worldPulseColumn: some View {
        let probes: [(String, Int?)] = [
            ("Apple", state.diagnostics.appleLatencyMs),
            ("Google", state.diagnostics.googleLatencyMs),
            ("GitHub", state.diagnostics.githubLatencyMs),
            ("CF", state.diagnostics.cloudflareLatencyMs),
            ("Baidu", state.diagnostics.baiduLatencyMs)
        ]

        return VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text("全球脉搏")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    state.runDiagnostics()
                } label: {
                    HStack(spacing: 4) {
                        if state.diagnostics.isRunning {
                            ProgressView().controlSize(.mini).scaleEffect(0.65)
                        } else {
                            Image(systemName: "waveform")
                                .font(.system(size: 10.5, weight: .bold))
                        }
                        Text(state.diagnostics.isRunning ? "探测中" : "测速")
                            .font(.system(size: 11, weight: .bold))
                    }
                    .foregroundStyle(BrandColors.accentBlue)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(BrandColors.accentBlue.opacity(0.14), in: Capsule())
                }
                .buttonStyle(TactileScaleButtonStyle(scale: 0.92))
                .disabled(state.diagnostics.isRunning)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(state.diagnostics.exitIp == "--" ? "点击探测出口 IP" : state.diagnostics.exitIp)
                    .font(.system(size: 17, weight: .bold, design: .monospaced))
                    .lineLimit(1)
                Text(state.diagnostics.exitRegion == "--" ? "等待检测出口地理归属" : state.diagnostics.exitRegion)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(BrandColors.panelRecessed(scheme), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            Spacer(minLength: 0)

            HStack(alignment: .bottom, spacing: 8) {
                ForEach(probes, id: \.0) { label, ms in
                    equalizerBar(label: label, ms: ms)
                }
            }
            .padding(.horizontal, 4)
        }
        .padding(16)
        .spatialPanel(cornerRadius: 22)
    }

    private func equalizerBar(label: String, ms: Int?) -> some View {
        let tint: Color = {
            guard let ms else { return .secondary.opacity(0.35) }
            if ms <= 0 { return BrandColors.accentRed }
            if ms < 160 { return BrandColors.accentGreen }
            if ms < 400 { return BrandColors.accentOrange }
            return BrandColors.accentRed
        }()

        let heightRatio: CGFloat = {
            guard let ms else { return 0.24 }
            if ms <= 0 { return 0.14 }
            let clamped = min(max(Double(ms), 25), 750)
            return CGFloat(1.0 - ((clamped - 25.0) / 725.0) * 0.72)
        }()

        return VStack(spacing: 4) {
            Text(ms == nil ? "--" : (ms! > 0 ? "\(ms!)" : "×"))
                .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(ms == nil ? Color.secondary.opacity(0.65) : tint)

            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(BrandColors.panelRecessed(scheme))
                    .frame(height: 62)
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [tint, tint.opacity(0.55)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(height: max(8, 62 * heightRatio))
                    .animation(.spring(response: 0.45, dampingFraction: 0.72), value: heightRatio)
            }

            Text(label)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Isolated 1Hz Telemetry Leaf Views (Zero OverviewView Body Invalidation!)

private struct HorizonWaveformLeaf: View {
    let state: AppState
    let isActiveTab: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        TrafficWaveformView(
            history: state.trafficHistory,
            isActive: state.isRunning && state.isDashboardVisible && isActiveTab,
            isFocused: state.isDashboardFocused,
            isDark: scheme == .dark
        )
    }
}

private struct HorizonUptimeLeaf: View {
    let state: AppState

    var body: some View {
        // Driven by existing 1Hz traffic timestamp — ZERO SwiftUI TimelineView DisplayLink hooks!
        let now = Date(timeIntervalSinceReferenceDate: state.currentTraffic.timestamp)
        Text(Formatters.formatUptime(since: state.connectedSince, now: now))
            .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
            .monospacedDigit()
            .foregroundStyle(.secondary)
    }
}

private struct HorizonLiveMetricsLeaf: View {
    let state: AppState

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .lastTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Circle().fill(BrandColors.accentGreen).frame(width: 6.5, height: 6.5)
                        Text("DOWNLOAD")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .tracking(1.1)
                            .foregroundStyle(.secondary)
                    }
                    Text(Formatters.formatSpeed(state.currentTraffic.downBytesPerSec))
                        .font(.system(size: 46, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 2) {
                    HStack(spacing: 6) {
                        Circle().fill(BrandColors.accentOrange).frame(width: 6.5, height: 6.5)
                        Text("UPLOAD")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .tracking(1.1)
                            .foregroundStyle(.secondary)
                    }
                    Text(Formatters.formatSpeed(state.currentTraffic.upBytesPerSec))
                        .font(.system(size: 25, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.primary.opacity(0.90))
                }
            }

            Spacer(minLength: 12)

            HStack(spacing: 22) {
                horizonStat("累计下载", Formatters.formatBytes(state.totalDownloadBytes))
                horizonStat("累计上传", Formatters.formatBytes(state.totalUploadBytes))
                horizonStat("活跃连接", "\(state.activeConnections.count)")
                if let first = state.proxyGroups.first {
                    horizonStat(first.name, first.now)
                }
                Spacer()
                Text("核心 \(state.coreVersion)")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private func horizonStat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1.5) {
            Text(title)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
    }
}

private struct OverviewBottomTelemetryLeaf: View {
    let state: AppState
    let onOpenPolicies: () -> Void
    let onOpenActivity: () -> Void
    let onOpenProfiles: () -> Void
    let onOpenTools: () -> Void

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Group {
            if state.isRunning && !state.activeConnections.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        HStack(spacing: 6) {
                            Circle().fill(BrandColors.accentGreen).frame(width: 6, height: 6)
                            Text("实时活跃连接")
                                .font(.system(size: 12.5, weight: .bold))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("进入流量雷达 (\(state.activeConnections.count)) →") {
                            onOpenActivity()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(BrandColors.accentBlue)
                    }

                    HStack(spacing: 10) {
                        ForEach(state.activeConnections.prefix(3)) { conn in
                            Button { onOpenActivity() } label: {
                                HStack(spacing: 9) {
                                    ProcessMonogramBadge(processName: conn.process.isEmpty ? conn.host : conn.process)
                                    VStack(alignment: .leading, spacing: 1.5) {
                                        Text(conn.host.isEmpty ? conn.destinationIP : conn.host)
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        Text("\(conn.process.isEmpty ? conn.network : conn.process) · ↓ \(Formatters.formatBytes(conn.downloadBytes))")
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 4)
                                    PolicyTag(policy: conn.primaryPolicy)
                                }
                                .padding(.horizontal, 11)
                                .padding(.vertical, 8)
                                .frame(maxWidth: .infinity)
                                .background(BrandColors.panelRecessed(scheme), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(14)
                .spatialPanel(cornerRadius: 20)
            } else {
                HStack(spacing: 12) {
                    quickShortcutCard(
                        icon: "arrow.triangle.branch",
                        tint: BrandColors.accentBlue,
                        title: "策略矩阵",
                        subtitle: "\(state.proxyGroups.count) 组 · 全网测速",
                        action: onOpenPolicies
                    )
                    quickShortcutCard(
                        icon: "doc.text.fill",
                        tint: BrandColors.accentPurple,
                        title: "配置与分流规则",
                        subtitle: "\(state.parsedActiveConfig.rules.count) 条规则 · 拖入 .conf 即刻导入",
                        action: onOpenProfiles
                    )
                    quickShortcutCard(
                        icon: "magnifyingglass",
                        tint: BrandColors.accentOrange,
                        title: "规则匹配探测",
                        subtitle: "输入域名即时查看命中策略与端口",
                        action: onOpenTools
                    )
                }
            }
        }
    }

    private func quickShortcutCard(
        icon: String,
        tint: Color,
        title: String,
        subtitle: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 34, height: 34)
                    .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
            .spatialPanel(cornerRadius: 18)
        }
        .buttonStyle(TactileScaleButtonStyle(scale: 0.97))
        .hoverLift(scale: 1.012)
    }
}

// MARK: - Interactive Slide-or-Click Ignition Glass Track

private struct SlideToIgniteControl: View {
    @Binding var progress: CGFloat
    let isStarting: Bool
    let onIgnite: () -> Void

    @Environment(\.colorScheme) private var scheme
    @State private var isDragging = false

    var body: some View {
        GeometryReader { geo in
            let knobW: CGFloat = 108
            let pad: CGFloat = 4
            let maxTravel = max(geo.size.width - knobW - pad * 2, 1)
            let offsetX = progress * maxTravel
            let morphWhite = progress > 0.45

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(BrandColors.panelRecessed(scheme))

                Capsule()
                    .fill(BrandColors.accentGreen.opacity(0.24))
                    .frame(width: knobW + offsetX + pad)
                    .opacity(Double(progress))

                HStack {
                    Spacer()
                    HStack(spacing: 4) {
                        Text("滑动或点击启动")
                            .font(.system(size: 12.5, weight: .medium))
                        Image(systemName: "chevron.right.2")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .foregroundStyle(Color.secondary)
                    .opacity(Double(1.0 - min(progress * 1.6, 1.0)))
                    .padding(.trailing, 18)
                }

                HStack(spacing: 6) {
                    if isStarting {
                        ProgressView().controlSize(.small).scaleEffect(0.7)
                    } else {
                        Image(systemName: morphWhite ? "checkmark" : "bolt.fill")
                            .font(.system(size: 12.5, weight: .bold))
                    }
                    Text(isStarting ? "启动中" : (morphWhite ? "松手" : "启动"))
                        .font(.system(size: 13, weight: .semibold))
                }
                .foregroundStyle(.white)
                .frame(width: knobW, height: geo.size.height - pad * 2)
                .background(
                    Capsule()
                        .fill(BrandColors.accentGreenFill)
                )
                .scaleEffect(x: isDragging ? 1.04 : 1.0, y: isDragging ? 0.95 : 1.0)
                .offset(x: pad + offsetX)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { val in
                            guard !isStarting else { return }
                            isDragging = true
                            progress = min(max(val.translation.width / maxTravel, 0), 1)
                        }
                        .onEnded { val in
                            guard !isStarting else {
                                isDragging = false
                                return
                            }
                            isDragging = false
                            let isTap = abs(val.translation.width) < 8 && abs(val.translation.height) < 8
                            if isTap || progress >= 0.56 {
                                withAnimation(.spring(response: 0.32, dampingFraction: 0.72)) {
                                    progress = 1.0
                                }
                                onIgnite()
                                Task {
                                    try? await Task.sleep(for: .milliseconds(450))
                                    withAnimation(.easeOut(duration: 0.25)) { progress = 0 }
                                }
                            } else {
                                withAnimation(.spring(response: 0.38, dampingFraction: 0.66)) {
                                    progress = 0
                                }
                            }
                        }
                )
            }
        }
    }
}
