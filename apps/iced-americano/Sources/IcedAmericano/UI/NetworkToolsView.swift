import AppKit
import IcedAmericanoCore
import SwiftUI

struct NetworkToolsView: View {
    @Bindable var state: AppState
    @Environment(\.colorScheme) private var scheme

    @State private var portInput = ""
    @State private var testUrlInput = ""
    @State private var ruleTestInput = ""
    @State private var ruleTestResult: ParsedRule?
    @State private var hasTestedRule = false
    @State private var installingHelper = false
    @Namespace private var themeNS

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 16) {
                // Header
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("工作台")
                            .font(.system(size: 30, weight: .bold, design: .rounded))
                        Text("规则即时探测 · 端口与局域网共享 · 增强模式助手与偏好")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }

                // 1. Spotlight-Style Instant Rule Matcher Console
                spotlightRuleConsole

                // 2. Asymmetric 2-Column Architectural Workbench
                HStack(alignment: .top, spacing: 14) {
                    networkPortReactor
                        .frame(maxWidth: .infinity)
                    helperAndTerminalColumn
                        .frame(maxWidth: .infinity)
                }

                // 3. Minimalist Preferences & Brand Signature
                preferencesDeck
            }
            .padding(.horizontal, 24)
            .padding(.top, 62)
            .padding(.bottom, 92)
        }
        .onAppear {
            portInput = "\(state.settings.mixedPort)"
            testUrlInput = state.settings.latencyTestUrl
            state.refreshHelperStatus()
        }
    }

    // MARK: - Spotlight Rule Matcher Console

    private var spotlightRuleConsole: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(BrandColors.accentBlue)

                TextField("输入任意域名或网址测试分流规则，例如 api.openai.com …", text: $ruleTestInput)
                    .textFieldStyle(.plain)
                    .font(.system(size: 15, weight: .medium, design: .monospaced))
                    .onSubmit { runRuleMatch() }

                if !ruleTestInput.isEmpty {
                    Button {
                        ruleTestInput = ""
                        hasTestedRule = false
                        ruleTestResult = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }

                Button("立即匹配") { runRuleMatch() }
                    .buttonStyle(.plain)
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(BrandColors.accentGreenFill, in: Capsule())
                    .disabled(ruleTestInput.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)

            if hasTestedRule {
                HStack(spacing: 10) {
                    if let matched = ruleTestResult {
                        Image(systemName: "checkmark.seal.fill")
                            .foregroundStyle(BrandColors.accentGreen)
                        if matched.index < 0 {
                            Text("本地覆写")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(BrandColors.accentOrange)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(BrandColors.accentOrange.opacity(0.16), in: Capsule())
                        }
                        Text(matched.rawLine.isEmpty ? "\(matched.type),\(matched.matcher),\(matched.policy)" : matched.rawLine)
                            .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                            .textSelection(.enabled)
                        Spacer()
                        PolicyTag(policy: matched.policy)
                    } else {
                        Image(systemName: "minus.circle")
                            .foregroundStyle(.secondary)
                        Text("未命中本地规则")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
                .background(BrandColors.panelRecessed(scheme), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .padding(.horizontal, 14)
                .padding(.bottom, 14)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .spatialPanel(cornerRadius: 22)
        .animation(.spring(response: 0.28, dampingFraction: 0.78), value: hasTestedRule)
    }

    // MARK: - Left Column: Port & Network Reactor

    private var networkPortReactor: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("端口与协议栈")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.secondary)

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("HTTP / SOCKS5 混合端口")
                        .font(.system(size: 13.5, weight: .semibold))
                    Text("单端口同时承载 HTTP 与 SOCKS5")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                HStack(spacing: 6) {
                    TextField("6152", text: $portInput)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14, weight: .bold, design: .monospaced))
                        .multilineTextAlignment(.center)
                        .frame(width: 70)
                        .padding(.vertical, 6)
                        .background(BrandColors.panelRecessed(scheme), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    Button("应用") {
                        if let p = Int(portInput.trimmingCharacters(in: .whitespaces)) {
                            state.setMixedPort(p)
                            portInput = "\(state.settings.mixedPort)"
                            state.showToast("端口已切换为 \(state.settings.mixedPort)")
                        }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(BrandColors.accentBlue)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(BrandColors.accentBlue.opacity(0.14), in: Capsule())
                }
            }

            Divider().opacity(0.35)

            Toggle(isOn: Binding(get: { state.settings.allowLan }, set: { state.setAllowLan($0) })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("局域网共享代理")
                        .font(.system(size: 13.5, weight: .semibold))
                    Text("让同一 Wi-Fi 下的手机 / iPad 共享本机代理")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.switch)

            if state.settings.allowLan {
                let lanAddr = "\(state.localLanIP ?? "127.0.0.1"):\(String(state.effectiveMixedPort))"
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(lanAddr, forType: .string)
                    state.showToast("已复制局域网代理地址 \(lanAddr)")
                } label: {
                    HStack {
                        Image(systemName: "wifi").foregroundStyle(BrandColors.accentGreen)
                        Text(lanAddr)
                            .font(.system(size: 15, weight: .bold, design: .monospaced))
                            .foregroundStyle(BrandColors.accentGreen)
                        Spacer()
                        Text("点击复制").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(BrandColors.accentGreen.opacity(0.13), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
            }

            Divider().opacity(0.35)

            Toggle(isOn: Binding(get: { state.settings.fakeIpEnabled }, set: { state.setFakeIpEnabled($0) })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Fake-IP 零延迟解析")
                        .font(.system(size: 13.5, weight: .semibold))
                    Text("增强模式下规避本地 DNS 污染并缩短首包耗时")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.switch)

            Divider().opacity(0.35)

            Toggle(isOn: Binding(get: { state.settings.ipv6Enabled }, set: { state.setIPv6Enabled($0) })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("双栈 IPv6 转发")
                        .font(.system(size: 13.5, weight: .semibold))
                    Text("启用 IPv6 节点与 AAAA 解析")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.switch)

            Divider().opacity(0.35)

            Toggle(isOn: Binding(get: { state.settings.processMatchEnabled }, set: { state.setProcessMatchEnabled($0) })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("实时进程识别与进程规则")
                        .font(.system(size: 13.5, weight: .semibold))
                    Text("默认关闭以获得最高并发吞吐与最低内存；需按 App 进程分流或查看进程名时开启")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.switch)

            Divider().opacity(0.35)

            Toggle(isOn: Binding(get: { !state.settings.tunStrictRoute }, set: { state.setTunStrictRoute(!$0) })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("VPN / Docker / K8s 路由共存模式")
                        .font(.system(size: 13.5, weight: .semibold))
                    Text("关闭 TUN strict-route，避免同时开公司 VPN（WireGuard / Tailscale / WARP）或 Docker 时断联")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.switch)
        }
        .padding(18)
        .spatialPanel(cornerRadius: 22)
    }

    // MARK: - Right Column: TUN Helper & Terminal Export

    private var helperAndTerminalColumn: some View {
        VStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 12) {
                Text("增强模式特权助手")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.secondary)

                HStack(spacing: 12) {
                    let helperTint: Color = !state.helperStatus.installed
                        ? BrandColors.accentOrange
                        : (state.helperNeedsUpdate ? BrandColors.accentOrange : BrandColors.accentGreen)
                    Image(systemName: state.helperNeedsUpdate ? "arrow.triangle.2.circlepath.circle.fill" : "shield.lefthalf.filled")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(helperTint)
                        .frame(width: 40, height: 40)
                        .background(
                            helperTint.opacity(0.15),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                    VStack(alignment: .leading, spacing: 2) {
                        Text(
                            !state.helperStatus.installed
                                ? "尚未安装"
                                : (state.helperNeedsUpdate ? "发现新版内核 / 助手组件" : "已就绪 · v\(state.helperStatus.version)")
                        )
                        .font(.system(size: 14, weight: .bold))
                        Text(
                            !state.helperStatus.installed
                                ? "一次性 Touch ID 授权，接管终端与全系统流量"
                                : (state.helperNeedsUpdate ? "已安装的 /Library 特权组件与当前 App 版本不一致，建议同步升级" : "后续开关 TUN 无需再输密码")
                        )
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    }
                    Spacer()
                }

                HStack(spacing: 8) {
                    if state.helperStatus.installed {
                        if state.helperNeedsUpdate {
                            Button(state.isUpgradingHelper ? "正在升级…" : "一键同步升级") {
                                Task {
                                    do {
                                        try await state.upgradeEnhancedHelper()
                                    } catch {
                                        state.showToast(error.localizedDescription)
                                    }
                                }
                            }
                            .buttonStyle(TactileScaleButtonStyle(scale: 0.94))
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(BrandColors.accentOrange, in: Capsule())
                            .disabled(state.isUpgradingHelper)
                        }
                        Button("卸载助手") { state.uninstallEnhancedHelper() }
                            .buttonStyle(.plain)
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(BrandColors.accentRed)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(BrandColors.accentRed.opacity(0.14), in: Capsule())
                    } else {
                        Button(installingHelper ? "正在授权…" : "一键安装助手") {
                            installingHelper = true
                            Task {
                                defer { installingHelper = false }
                                do {
                                    try await state.installEnhancedHelper()
                                    state.showToast("增强模式助手安装成功")
                                } catch {
                                    state.showToast(error.localizedDescription)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(BrandColors.accentGreenFill, in: Capsule())
                        .disabled(installingHelper)
                    }

                    Button("刷新 DNS 缓存") { state.flushDnsCache() }
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(BrandColors.panelRecessed(scheme), in: Capsule())
                }
            }
            .padding(18)
            .spatialPanel(cornerRadius: 22)

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("终端环境变量（含 no_proxy）")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("zsh / bash") { state.copyTerminalProxyCommand(fish: false) }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(BrandColors.accentBlue)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4.5)
                        .background(BrandColors.accentBlue.opacity(0.14), in: Capsule())
                    Button("fish") { state.copyTerminalProxyCommand(fish: true) }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4.5)
                        .background(BrandColors.panelRecessed(scheme), in: Capsule())
                    Button("unset") { state.copyTerminalUnsetCommand(fish: false) }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(BrandColors.accentRed)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4.5)
                        .background(BrandColors.accentRed.opacity(0.12), in: Capsule())
                }

                Text(state.terminalProxyCommand(fish: false))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .padding(11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(BrandColors.panelRecessed(scheme), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .padding(18)
            .spatialPanel(cornerRadius: 22)
        }
    }

    // MARK: - Preferences & Brand Card

    private var preferencesDeck: some View {
        VStack(spacing: 14) {
            HStack {
                Text("外观主题")
                    .font(.system(size: 13.5, weight: .semibold))
                Spacer()
                HStack(spacing: 2) {
                    ForEach(ThemeMode.allCases) { mode in
                        let sel = state.settings.themeMode == mode
                        Button {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.74)) {
                                state.setThemeMode(mode)
                            }
                        } label: {
                            Text(mode.label)
                                .font(.system(size: 12, weight: sel ? .bold : .medium))
                                .foregroundStyle(sel ? .primary : .secondary)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 6)
                                .background {
                                    if sel {
                                        Capsule()
                                            .fill(scheme == .dark ? Color.black.opacity(0.45) : Color.white)
                                            .matchedGeometryEffect(id: "theme_pill", in: themeNS)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(3)
                .background(BrandColors.panelRecessed(scheme), in: Capsule())
            }

            Divider().opacity(0.35)

            LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], spacing: 12) {
                Toggle("菜单栏显示实时网速", isOn: Binding(get: { state.settings.showMenuBarSpeed }, set: { state.setShowMenuBarSpeed($0) }))
                    .toggleStyle(.switch)
                Toggle("登录 macOS 时自启动", isOn: Binding(get: { state.settings.launchAtLogin }, set: { state.setLaunchAtLogin($0) }))
                    .toggleStyle(.switch)
                Toggle("打开应用自动开启代理", isOn: Binding(get: { state.settings.autoStartCore }, set: { state.setAutoStartCore($0) }))
                    .toggleStyle(.switch)
                Toggle("托管订阅自动更新", isOn: Binding(get: { state.settings.autoUpdateSubscriptions }, set: { state.setAutoUpdateSubscriptions($0) }))
                    .toggleStyle(.switch)
            }

            Divider().opacity(0.35)

            HStack {
                Text("测速目标 URL")
                    .font(.system(size: 13.5, weight: .semibold))
                Spacer()
                TextField("http://www.gstatic.com/generate_204", text: $testUrlInput)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12, design: .monospaced))
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6.5)
                    .frame(width: 310)
                    .background(BrandColors.panelRecessed(scheme), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                Button("保存") {
                    if state.setLatencyTestUrl(testUrlInput) {
                        testUrlInput = state.settings.latencyTestUrl
                        state.showToast("测速 URL 已保存")
                    } else {
                        state.showToast("请输入有效的 http(s) 测速 URL")
                    }
                }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(BrandColors.accentBlue)
                .padding(.horizontal, 12)
                .padding(.vertical, 6.5)
                .background(BrandColors.accentBlue.opacity(0.14), in: Capsule())
            }

            Divider().opacity(0.35)

            HStack(spacing: 12) {
                AppIconBadge(size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text("冰美式 · macOS Pro Dark Edition")
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                    Text("当前版本 \(state.updater.currentDisplayVersion) · Apple Silicon ARM64 核心 \(state.coreVersion)")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                IcedAmericanoUpdateControl(updater: state.updater)
            }
        }
        .padding(18)
        .spatialPanel(cornerRadius: 22)
    }

    private func runRuleMatch() {
        let allRules = ConfigParser.parseOverrideRules(state.localOverrides.prependRules) + state.parsedActiveConfig.rules
        ruleTestResult = ConfigParser.matchDomainRule(rules: allRules, input: ruleTestInput)
        hasTestedRule = true
    }
}

private struct IcedAmericanoUpdateControl: View {
    @ObservedObject var updater: MacToolsUpdater
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 8) {
            if let rel = updater.status.availableRelease {
                Button {
                    updater.presentUpdateWindow()
                } label: {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(BrandColors.accentGreen)
                            .frame(width: 6, height: 6)
                        Text("一键更新 v\(rel.version)")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7.5)
                    .background(BrandColors.accentGreenFill, in: Capsule())
                }
                .buttonStyle(TactileScaleButtonStyle(scale: 0.94))
            } else {
                if case .upToDate = updater.status {
                    Text("已是最新")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(BrandColors.accentGreen)
                } else if case .checking = updater.status {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.72)
                }
                Button {
                    updater.checkForUpdates(manual: true, openWindow: true)
                } label: {
                    Text("检查更新")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 7)
                        .background(BrandColors.panelRecessed(scheme), in: Capsule())
                }
                .buttonStyle(TactileScaleButtonStyle(scale: 0.94))
                .disabled(updater.status.isBusy)
            }
        }
    }
}
