import AppKit
import IcedAmericanoCore
import SwiftUI
import UniformTypeIdentifiers

struct ProfilesRulesView: View {
    @Bindable var state: AppState
    @Environment(\.colorScheme) private var scheme

    @State private var showImportSheet = false
    @State private var editingProfile: ConfigProfile?
    @State private var ruleQuery = ""
    @State private var subTab = 0
    @Namespace private var subTabNS

    // Local Override Editor draft state
    @State private var newRuleType = "DOMAIN-SUFFIX"
    @State private var newRuleMatcher = ""
    @State private var newRulePolicy = "DIRECT"
    @State private var hostsDraft = ""
    @State private var fakeIpDraft = ""
    @State private var routeExcludeDraft = ""
    @State private var skipProxyDraft = ""

    private var overrideParsedRules: [ParsedRule] {
        ConfigParser.parseOverrideRules(state.localOverrides.prependRules)
    }

    private var filteredRules: [ParsedRule] {
        let q = ruleQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let rules = overrideParsedRules + state.parsedActiveConfig.rules
        guard !q.isEmpty else { return rules }
        return rules.filter {
            $0.type.lowercased().contains(q) ||
            $0.matcher.lowercased().contains(q) ||
            $0.policy.lowercased().contains(q)
        }
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 16) {
                // Editorial header + floating controls
                HStack(alignment: .bottom, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("配置与规则")
                            .font(.system(size: 30, weight: .bold, design: .rounded))
                        Text("支持 .conf 与 YAML · 拖拽文件到窗口任意位置即可导入")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    HStack(spacing: 2) {
                        subTabPill("配置 (\(state.profiles.count))", index: 0)
                        subTabPill("规则 (\(overrideParsedRules.count + state.parsedActiveConfig.rules.count))", index: 1)
                        subTabPill("本地覆写 (\(state.localOverrides.totalCount))", index: 3)
                        subTabPill("Host (\(state.parsedActiveConfig.hosts.count + ConfigParser.parseOverrideHosts(state.localOverrides.customHosts).count))", index: 2)
                    }
                    .padding(3)
                    .nativeLiquidGlass(in: Capsule())

                    if subTab == 0 {
                        Button { pickLocalConfigFile() } label: {
                            Label("文件", systemImage: "folder")
                                .font(.system(size: 12, weight: .semibold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7.5)
                                .nativeLiquidGlass(in: Capsule(), interactive: true)
                        }
                        .buttonStyle(TactileScaleButtonStyle(scale: 0.94))

                        Button { showImportSheet = true } label: {
                            Label("导入订阅", systemImage: "plus")
                                .font(.system(size: 12.5, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 7.5)
                                .background(
                                    LinearGradient(colors: [BrandColors.accentBlue, Color(red: 0.02, green: 0.38, blue: 0.92)], startPoint: .topLeading, endPoint: .bottomTrailing),
                                    in: Capsule()
                                )
                                .shadow(color: BrandColors.accentBlue.opacity(0.30), radius: 8, y: 3)
                        }
                        .buttonStyle(TactileScaleButtonStyle(scale: 0.94))
                    } else if subTab == 1 {
                        HStack(spacing: 6) {
                            Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(.secondary)
                            TextField("搜索规则或策略…", text: $ruleQuery)
                                .textFieldStyle(.plain)
                                .font(.system(size: 12.5))
                                .frame(width: 170)
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7.5)
                        .nativeLiquidGlass(in: Capsule())
                    }
                }

                if subTab == 0 {
                    profilesGrid
                } else if subTab == 1 {
                    rulesList
                } else if subTab == 3 {
                    localOverrideEditor
                } else {
                    hostsList
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 62)
            .padding(.bottom, 92)
        }
        .onAppear {
            syncAllOverrideDraftsFromState()
            if !availablePolicies.contains(newRulePolicy) {
                newRulePolicy = "DIRECT"
            }
        }
        .onChange(of: state.localOverrides) { oldVal, newVal in
            syncChangedOverrideDrafts(old: oldVal, new: newVal)
        }
        .onChange(of: state.activeProfile.id) { _, _ in
            if !availablePolicies.contains(newRulePolicy) {
                newRulePolicy = "DIRECT"
            }
        }
        .sheet(isPresented: $showImportSheet) {
            ImportProfileSheet(
                onImportUrl: { url, name in
                    state.importProfileFromUrl(url, customName: name)
                    showImportSheet = false
                },
                onImportText: { name, raw in
                    state.importProfileFromText(name: name, rawContent: raw)
                    showImportSheet = false
                }
            )
        }
        .sheet(item: $editingProfile) { profile in
            ProfileEditorSheet(
                profile: profile,
                previewYaml: { raw in state.previewConvertedYaml(raw) },
                onSave: { newName, newRaw in
                    state.updateProfileContent(profile, newName: newName, newRaw: newRaw)
                    editingProfile = nil
                }
            )
        }
    }

    private func subTabPill(_ title: String, index: Int) -> some View {
        let selected = subTab == index
        return Button {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.75)) { subTab = index }
        } label: {
            Text(title)
                .font(.system(size: 12, weight: selected ? .bold : .medium))
                .foregroundStyle(selected ? .primary : .secondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background {
                    if selected {
                        Capsule()
                            .fill(scheme == .dark ? Color.black.opacity(0.45) : Color.black.opacity(0.085))
                            .matchedGeometryEffect(id: "cfg_tab", in: subTabNS)
                    }
                }
        }
        .buttonStyle(.plain)
    }

    private var profilesGrid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 340), spacing: 14)], spacing: 14) {
            ForEach(state.profiles) { profile in
                let isActive = profile.id == state.activeProfile.id
                ZStack {
                    if isActive {
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .fill(
                                RadialGradient(
                                    colors: [
                                        BrandColors.accentBlue.opacity(scheme == .dark ? 0.24 : 0.14),
                                        BrandColors.accentBlue.opacity(0.02)
                                    ],
                                    center: .topLeading,
                                    startRadius: 8,
                                    endRadius: 320
                                )
                            )
                    }

                    VStack(alignment: .leading, spacing: 14) {
                        HStack(alignment: .top) {
                            HStack(spacing: 11) {
                                Image(systemName: isActive ? "checkmark.circle.fill" : "doc.text.fill")
                                    .font(.system(size: 20))
                                    .foregroundStyle(isActive ? BrandColors.accentBlue : .secondary)
                                    .frame(width: 40, height: 40)
                                    .background(
                                        (isActive ? BrandColors.accentBlue : Color.secondary).opacity(0.14),
                                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    )
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(profile.name)
                                        .font(.system(size: 16, weight: .bold, design: .rounded))
                                        .foregroundStyle(isActive ? BrandColors.accentBlue : .primary)
                                        .lineLimit(1)
                                    HStack(spacing: 6) {
                                        if profile.sourceUrl != nil {
                                            Text("托管订阅")
                                                .font(.system(size: 10, weight: .bold))
                                                .foregroundStyle(BrandColors.accentGreen)
                                                .padding(.horizontal, 7)
                                                .padding(.vertical, 2)
                                                .background(BrandColors.accentGreen.opacity(0.14), in: Capsule())
                                        }
                                        Text(profile.isYaml ? "YAML" : ".conf")
                                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 2)
                                            .background(BrandColors.pill(scheme), in: Capsule())
                                    }
                                }
                            }

                            Spacer()

                            HStack(spacing: 6) {
                                if profile.sourceUrl != nil {
                                    iconCircleBtn("arrow.clockwise", tint: BrandColors.accentBlue) {
                                        state.refreshSubscription(profile)
                                    }
                                }
                                iconCircleBtn("pencil", tint: .primary) {
                                    editingProfile = profile
                                }
                                if state.profiles.count > 1 {
                                    iconCircleBtn("trash", tint: BrandColors.accentRed) {
                                        state.deleteProfile(profile.id)
                                    }
                                }
                            }
                        }

                        // Metric chips row
                        HStack(spacing: 8) {
                            metricChip("\(profile.proxyCount)", "节点")
                            metricChip("\(profile.groupCount)", "策略组")
                            metricChip("\(profile.ruleCount)", "规则")
                            Spacer()
                            Text(Formatters.formatTimestamp(profile.updatedAtMs))
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.tertiary)
                        }

                        if let usage = profile.subscriptionUsage, (usage.totalBytes > 0 || usage.expireTimestamp != nil) {
                            subscriptionUsageBar(usage)
                        }
                    }
                    .padding(18)
                }
                .spatialPanel(cornerRadius: 22)
                .hoverLift(scale: 1.012)
                .contentShape(Rectangle())
                .onTapGesture { state.selectProfile(profile.id) }
            }
        }
    }

    private func iconCircleBtn(_ icon: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(tint)
                .frame(width: 30, height: 30)
                .background(BrandColors.panelRecessed(scheme), in: Circle())
        }
        .buttonStyle(TactileScaleButtonStyle(scale: 0.88))
    }

    private func metricChip(_ value: String, _ label: String) -> some View {
        HStack(spacing: 4) {
            Text(value)
                .font(.system(size: 12.5, weight: .bold, design: .rounded))
                .monospacedDigit()
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(BrandColors.panelRecessed(scheme), in: Capsule())
    }

    private func subscriptionUsageBar(_ usage: SubscriptionUsage) -> some View {
        let ratio = usage.usedRatio
        let barTint: Color = ratio > 0.9 ? BrandColors.accentRed : (ratio > 0.75 ? BrandColors.accentOrange : BrandColors.accentBlue)
        return VStack(alignment: .leading, spacing: 5) {
            if usage.totalBytes > 0 {
                // Zero-GeometryReader progress bar to keep LazyVGrid 120fps scrolling smooth
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(BrandColors.panelRecessed(scheme))
                    Capsule()
                        .fill(barTint)
                        .scaleEffect(x: max(0.015, CGFloat(ratio)), y: 1.0, anchor: .leading)
                }
                .frame(height: 5)
                .clipShape(Capsule())
            }
            HStack(spacing: 8) {
                if usage.totalBytes > 0 {
                    Text("已用 \(Formatters.formatBytes(usage.usedBytes)) / \(Formatters.formatBytes(usage.totalBytes))")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let exp = Formatters.formatExpiry(usage.expireTimestamp) {
                    Text(exp)
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(exp.contains("已到期") ? BrandColors.accentRed : .secondary)
                }
            }
        }
        .padding(.top, 2)
    }

    private var rulesList: some View {
        LazyVStack(spacing: 6) {
            ForEach(filteredRules) { rule in
                let isOverride = rule.index < 0
                HStack(spacing: 10) {
                    if isOverride {
                        Text("覆写")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(BrandColors.accentOrange)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(BrandColors.accentOrange.opacity(0.16), in: Capsule())
                    }
                    Text(rule.type)
                        .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .frame(width: 118, alignment: .leading)
                    Text(rule.matcher.isEmpty ? "默认兜底" : rule.matcher)
                        .font(.system(size: 12.5, design: .monospaced))
                        .lineLimit(1)
                        .textSelection(.enabled)
                    Spacer()
                    PolicyTag(policy: rule.policy)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .spatialPanel(cornerRadius: 12)
            }
        }
    }

    private var availablePolicies: [String] {
        var list = ["DIRECT", "REJECT"]
        for g in state.proxyGroups where !list.contains(g.name) {
            list.append(g.name)
        }
        return list
    }

    private var localOverrideEditor: some View {
        let ruleTypes = ["DOMAIN-SUFFIX", "DOMAIN", "DOMAIN-KEYWORD", "IP-CIDR", "PROCESS-NAME"]

        return VStack(alignment: .leading, spacing: 14) {
            // 1. Header Banner (matches profilesGrid / NetworkToolsView 22pt Spatial Deck)
            HStack(spacing: 12) {
                Image(systemName: "slider.horizontal.2.square.on.square")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(BrandColors.accentBlue)
                    .frame(width: 40, height: 40)
                    .background(BrandColors.accentBlue.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                VStack(alignment: .leading, spacing: 2.5) {
                    Text("持久化本地覆写层")
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                    Text("独立保存于 local_overrides.json，刷新远程订阅永不丢失；置顶规则优先级高于原始配置")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)

                Button {
                    state.applyDevCoexistencePreset()
                } label: {
                    Label("填入 VPN / Docker 共存预设", systemImage: "wand.and.stars")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(BrandColors.accentBlue)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 7.5)
                        .background(BrandColors.accentBlue.opacity(0.14), in: Capsule())
                }
                .buttonStyle(TactileScaleButtonStyle(scale: 0.94))
            }
            .padding(18)
            .spatialPanel(cornerRadius: 22)

            // 2. Sculpted Prepend Rule Builder (100% native borderless Menu pills — zero legacy AppKit Picker!)
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("置顶分流规则")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("按顺序最先匹配 · 共 \(state.localOverrides.prependRules.count) 条")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }

                HStack(spacing: 8) {
                    // Rule Type Pill Menu
                    Menu {
                        ForEach(ruleTypes, id: \.self) { t in
                            Button {
                                newRuleType = t
                            } label: {
                                if newRuleType == t {
                                    Label(t, systemImage: "checkmark")
                                } else {
                                    Text(t)
                                }
                            }
                        }
                    } label: {
                        Text(newRuleType)
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }
                    .menuStyle(.borderlessButton)
                    .frame(width: 146, alignment: .leading)
                    .padding(.horizontal, 11)
                    .frame(height: 34)
                    .background(BrandColors.panelRecessed(scheme), in: RoundedRectangle(cornerRadius: 11, style: .continuous))

                    // Matcher Input
                    HStack(spacing: 6) {
                        TextField(
                            newRuleType == "IP-CIDR" ? "例如 10.200.0.0/16" : (newRuleType == "PROCESS-NAME" ? "例如 Docker 或 curl" : "例如 git.corp.com 或 openai.com"),
                            text: $newRuleMatcher
                        )
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                        .onSubmit { addQuickOverrideRule() }

                        if !newRuleMatcher.isEmpty {
                            Button { newRuleMatcher = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 34)
                    .background(BrandColors.panelRecessed(scheme), in: RoundedRectangle(cornerRadius: 11, style: .continuous))

                    // Target Policy Pill Menu with colored policy dot
                    HStack(spacing: 6) {
                        Circle()
                            .fill(policyTint(newRulePolicy))
                            .frame(width: 6.5, height: 6.5)
                        Menu {
                            ForEach(availablePolicies, id: \.self) { p in
                                Button {
                                    newRulePolicy = p
                                } label: {
                                    if newRulePolicy == p {
                                        Label(p, systemImage: "checkmark")
                                    } else {
                                        Text(p)
                                    }
                                }
                            }
                        } label: {
                            Text(newRulePolicy)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                        .menuStyle(.borderlessButton)
                    }
                    .frame(width: 148, alignment: .leading)
                    .padding(.horizontal, 11)
                    .frame(height: 34)
                    .background(BrandColors.panelRecessed(scheme), in: RoundedRectangle(cornerRadius: 11, style: .continuous))

                    // Primary Gradient Action Pill
                    Button { addQuickOverrideRule() } label: {
                        Text("添加")
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16)
                            .frame(height: 34)
                            .background(
                                LinearGradient(
                                    colors: [BrandColors.accentBlue, Color(red: 0.02, green: 0.38, blue: 0.92)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                in: Capsule()
                            )
                            .shadow(color: BrandColors.accentBlue.opacity(0.26), radius: 6, y: 2)
                    }
                    .buttonStyle(TactileScaleButtonStyle(scale: 0.94))
                    .opacity(newRuleMatcher.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.45 : 1.0)
                    .disabled(newRuleMatcher.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if state.localOverrides.prependRules.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "info.circle")
                            .font(.system(size: 12))
                            .foregroundStyle(.tertiary)
                        Text("尚未添加置顶规则。你也可以在「活动 → 流量雷达」点击任意请求一键加入。")
                            .font(.system(size: 12))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.top, 2)
                } else {
                    VStack(spacing: 6) {
                        ForEach(Array(state.localOverrides.prependRules.enumerated()), id: \.element) { idx, line in
                            let pol = ConfigParser.parseOverrideRules([line]).first?.policy
                            HStack(spacing: 10) {
                                Text("#\(idx + 1)")
                                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                    .foregroundStyle(.tertiary)
                                    .frame(width: 24, alignment: .leading)
                                Text(line)
                                    .font(.system(size: 12.5, design: .monospaced))
                                    .textSelection(.enabled)
                                Spacer()
                                if let pol {
                                    PolicyTag(policy: pol)
                                }
                                Button {
                                    state.removeOverrideRule(at: idx)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(BrandColors.accentRed)
                                        .frame(width: 26, height: 26)
                                        .background(BrandColors.accentRed.opacity(0.14), in: Circle())
                                }
                                .buttonStyle(TactileScaleButtonStyle(scale: 0.88))
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(BrandColors.panelRecessed(scheme), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                    }
                }
            }
            .padding(18)
            .spatialPanel(cornerRadius: 22)

            // 3. 2x2 Network Coexistence & Hosts Spatial Cards
            HStack(alignment: .top, spacing: 14) {
                overrideListBox(
                    icon: "server.rack",
                    tint: BrandColors.accentBlue,
                    title: "自定义 Hosts",
                    subtitle: "每行一条 domain = ip",
                    placeholder: "git.internal.corp = 10.0.1.5",
                    text: $hostsDraft
                )
                overrideListBox(
                    icon: "network.badge.shield.half.filled",
                    tint: BrandColors.accentGreen,
                    title: "Fake-IP 过滤域名",
                    subtitle: "跳过 Fake-IP，返回真实解析",
                    placeholder: "*.corp\n*.internal\nhost.docker.internal",
                    text: $fakeIpDraft
                )
            }

            HStack(alignment: .top, spacing: 14) {
                overrideListBox(
                    icon: "point.topleft.down.to.point.bottomright.curvepath",
                    tint: BrandColors.accentOrange,
                    title: "TUN 排除网段",
                    subtitle: "不走 TUN，避免抢占公司 VPN / K8s",
                    placeholder: "10.200.0.0/16\n172.30.0.0/16",
                    text: $routeExcludeDraft
                )
                overrideListBox(
                    icon: "terminal",
                    tint: BrandColors.accentPurple,
                    title: "系统代理 & 终端 no_proxy 绕过",
                    subtitle: "同步注入系统代理绕过与终端环境变量",
                    placeholder: "*.internal\n*.corp\nhost.docker.internal",
                    text: $skipProxyDraft
                )
            }

            HStack(spacing: 12) {
                if hasUnsavedOverrideDrafts {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(BrandColors.accentOrange)
                            .frame(width: 6.5, height: 6.5)
                        Text("有未保存的文本更改")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(BrandColors.accentOrange)
                    }
                }
                Spacer()
                Button {
                    saveOverrideTextDrafts()
                } label: {
                    Label("保存覆写并热重载", systemImage: "checkmark.circle.fill")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 9.5)
                        .background(
                            LinearGradient(
                                colors: [BrandColors.accentBlue, Color(red: 0.02, green: 0.38, blue: 0.92)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            in: Capsule()
                        )
                        .shadow(color: BrandColors.accentBlue.opacity(0.30), radius: 8, y: 3)
                }
                .buttonStyle(TactileScaleButtonStyle(scale: 0.95))
            }
        }
    }

    private func policyTint(_ policy: String) -> Color {
        switch policy.uppercased() {
        case "DIRECT": return BrandColors.accentGreen
        case "REJECT", "REJECT-DROP": return BrandColors.accentRed
        default: return BrandColors.accentBlue
        }
    }

    private func overrideListBox(
        icon: String,
        tint: Color,
        title: String,
        subtitle: String,
        placeholder: String,
        text: Binding<String>
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 28, height: 28)
                    .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 13, weight: .bold))
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
            }

            ZStack(alignment: .topLeading) {
                TextEditor(text: text)
                    .font(.system(size: 12, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .background(Color.clear)
                    .focusEffectDisabled()
                    .padding(.horizontal, 8)
                    .padding(.vertical, 8)
                    .frame(height: 112)
                if text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(placeholder)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 9)
                        .allowsHitTesting(false)
                }
            }
            .background(BrandColors.panelRecessed(scheme), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .padding(18)
        .frame(maxWidth: .infinity)
        .spatialPanel(cornerRadius: 22)
    }

    private func addQuickOverrideRule() {
        let matcher = newRuleMatcher.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !matcher.isEmpty else { return }
        let suffix = newRuleType == "IP-CIDR" ? ",no-resolve" : ""
        let rule = "\(newRuleType),\(matcher),\(newRulePolicy)\(suffix)"
        state.addOverrideRule(rule)
        newRuleMatcher = ""
    }

    private func splitDraftLines(_ s: String) -> [String] {
        s.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
    }

    private var hasUnsavedOverrideDrafts: Bool {
        splitDraftLines(hostsDraft) != state.localOverrides.customHosts ||
        splitDraftLines(fakeIpDraft) != state.localOverrides.extraFakeIpFilters ||
        splitDraftLines(routeExcludeDraft) != state.localOverrides.extraRouteExcludes ||
        splitDraftLines(skipProxyDraft) != state.localOverrides.extraSkipProxy
    }

    private func syncAllOverrideDraftsFromState() {
        hostsDraft = state.localOverrides.customHosts.joined(separator: "\n")
        fakeIpDraft = state.localOverrides.extraFakeIpFilters.joined(separator: "\n")
        routeExcludeDraft = state.localOverrides.extraRouteExcludes.joined(separator: "\n")
        skipProxyDraft = state.localOverrides.extraSkipProxy.joined(separator: "\n")
    }

    private func syncChangedOverrideDrafts(old: LocalOverrideConfig, new: LocalOverrideConfig) {
        if old.customHosts != new.customHosts {
            hostsDraft = new.customHosts.joined(separator: "\n")
        }
        if old.extraFakeIpFilters != new.extraFakeIpFilters {
            fakeIpDraft = new.extraFakeIpFilters.joined(separator: "\n")
        }
        if old.extraRouteExcludes != new.extraRouteExcludes {
            routeExcludeDraft = new.extraRouteExcludes.joined(separator: "\n")
        }
        if old.extraSkipProxy != new.extraSkipProxy {
            skipProxyDraft = new.extraSkipProxy.joined(separator: "\n")
        }
    }

    private func saveOverrideTextDrafts() {
        var updated = state.localOverrides
        updated.customHosts = splitDraftLines(hostsDraft)
        updated.extraFakeIpFilters = splitDraftLines(fakeIpDraft)
        updated.extraRouteExcludes = splitDraftLines(routeExcludeDraft)
        updated.extraSkipProxy = splitDraftLines(skipProxyDraft)
        state.saveLocalOverrides(updated, toast: "本地覆写已保存并生效")
    }

    private var hostsList: some View {
        let overrideHosts = ConfigParser.parseOverrideHosts(state.localOverrides.customHosts)
        let allHosts = overrideHosts + state.parsedActiveConfig.hosts
        return Group {
            if allHosts.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "server.rack").font(.system(size: 32)).foregroundStyle(.tertiary)
                    Text("当前配置没有自定义 Host 映射").font(.system(size: 14, weight: .bold))
                    Text("可在「本地覆写」页或配置源码的 [Host] 段中添加 domain = ip 映射").font(.system(size: 12)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 260)
            } else {
                LazyVStack(spacing: 6) {
                    ForEach(Array(allHosts.enumerated()), id: \.offset) { idx, h in
                        HStack(spacing: 8) {
                            if idx < overrideHosts.count {
                                Text("覆写")
                                    .font(.system(size: 9.5, weight: .bold))
                                    .foregroundStyle(BrandColors.accentOrange)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(BrandColors.accentOrange.opacity(0.16), in: Capsule())
                            }
                            Text(h.domain).font(.system(size: 13, weight: .semibold, design: .monospaced)).textSelection(.enabled)
                            Spacer()
                            Text(h.value).font(.system(size: 12.5, design: .monospaced)).foregroundStyle(BrandColors.accentBlue).textSelection(.enabled)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .spatialPanel(cornerRadius: 12)
                    }
                }
            }
        }
    }

    private func pickLocalConfigFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.plainText, .yaml, UTType(filenameExtension: "conf") ?? .plainText]
        if panel.runModal() == .OK, let url = panel.url {
            state.importProfileFromFile(url)
        }
    }
}

private struct ImportProfileSheet: View {
    let onImportUrl: (String, String) -> Void
    let onImportText: (String, String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var mode = 0
    @State private var name = ""
    @State private var url = ""
    @State private var raw = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("导入配置")
                .font(.system(size: 19, weight: .bold, design: .rounded))

            Picker("", selection: $mode) {
                Text("托管订阅 URL").tag(0)
                Text("粘贴配置内容").tag(1)
            }
            .pickerStyle(.segmented)

            TextField("配置名称（可选，如 主力机场.conf）", text: $name)
                .textFieldStyle(.roundedBorder)

            if mode == 0 {
                TextField("粘贴托管配置 / 订阅链接 (https://...)", text: $url)
                    .textFieldStyle(.roundedBorder)
            } else {
                Text("支持 Surge .conf、Clash YAML、Base64 订阅，或直接粘贴 vless:// / hy2:// / trojan:// / ss:// / vmess:// 单节点链接")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                TextEditor(text: $raw)
                    .font(.system(size: 12, design: .monospaced))
                    .frame(height: 210)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                Button("导入") {
                    if mode == 0 { onImportUrl(url, name) }
                    else { onImportText(name, raw) }
                }
                .buttonStyle(.borderedProminent)
                .disabled(mode == 0 ? url.trimmingCharacters(in: .whitespaces).isEmpty : raw.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(22)
        .frame(width: 480)
    }
}

private struct ProfileEditorSheet: View {
    let profile: ConfigProfile
    let previewYaml: (String) -> String
    let onSave: (String, String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var raw: String
    @State private var tab = 0
    @State private var cachedPreview = ""

    init(profile: ConfigProfile, previewYaml: @escaping (String) -> String, onSave: @escaping (String, String) -> Void) {
        self.profile = profile
        self.previewYaml = previewYaml
        self.onSave = onSave
        _name = State(initialValue: profile.name)
        _raw = State(initialValue: profile.rawContent)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("配置源码")
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                Spacer()
                Picker("", selection: $tab) {
                    Text("原始配置").tag(0)
                    Text("运行转换预览").tag(1)
                }
                .pickerStyle(.segmented)
                .frame(width: 240)
            }
            .onChange(of: tab) { _, newTab in
                if newTab == 1 {
                    cachedPreview = previewYaml(raw)
                }
            }

            TextField("配置名称", text: $name)
                .textFieldStyle(.roundedBorder)

            if tab == 0 {
                TextEditor(text: $raw)
                    .font(.system(size: 12, design: .monospaced))
                    .frame(minHeight: 380)
            } else {
                ScrollView {
                    Text(cachedPreview)
                        .font(.system(size: 11.5, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                }
                .frame(minHeight: 380)
                .background(Color.black.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
            }

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                Button("保存并应用") { onSave(name, raw) }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 680, height: 540)
    }
}
