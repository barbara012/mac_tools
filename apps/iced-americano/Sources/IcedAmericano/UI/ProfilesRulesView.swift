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

    private var filteredRules: [ParsedRule] {
        let q = ruleQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let rules = state.parsedActiveConfig.rules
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
                        subTabPill("规则 (\(state.parsedActiveConfig.rules.count))", index: 1)
                        subTabPill("Host (\(state.parsedActiveConfig.hosts.count))", index: 2)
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
                } else {
                    hostsList
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 62)
            .padding(.bottom, 92)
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

    private var rulesList: some View {
        LazyVStack(spacing: 6) {
            ForEach(filteredRules) { rule in
                HStack(spacing: 10) {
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

    private var hostsList: some View {
        Group {
            if state.parsedActiveConfig.hosts.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "server.rack").font(.system(size: 32)).foregroundStyle(.tertiary)
                    Text("当前配置没有自定义 Host 映射").font(.system(size: 14, weight: .bold))
                    Text("可在配置源码的 [Host] 段中添加 domain = ip 映射").font(.system(size: 12)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 260)
            } else {
                LazyVStack(spacing: 6) {
                    ForEach(state.parsedActiveConfig.hosts) { h in
                        HStack {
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
                TextEditor(text: $raw)
                    .font(.system(size: 12, design: .monospaced))
                    .frame(height: 220)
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
