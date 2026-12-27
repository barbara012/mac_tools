import AppKit
import Carbon
import SnapTransCore
import SwiftUI

private enum SettingsTab: String, CaseIterable, Identifiable {
    case providers = "引擎与插件"
    case general = "快捷键与偏好"
    case prompts = "Prompt 预设"
    var id: String { rawValue }
}

struct SettingsView: View {
    @Bindable var state: AppState
    @Environment(\.colorScheme) private var scheme

    @State private var tab: SettingsTab = .providers
    @State private var selectedProviderId: String = ""
    @State private var selectedPromptId: String = ""
    @State private var hoveredRowId: String? = nil
    @State private var showApiKey = false
    @State private var testingProviderId: String? = nil
    @State private var testStatusMessage: String? = nil
    @State private var testStatusOk: Bool = true
    @State private var axTrusted = SelectionCaptureService.isAccessibilityTrusted()
    @Namespace private var tabNS

    var body: some View {
        VStack(spacing: 0) {
            // Top Bar (traffic lights sit cleanly on the left; segmented tabs dead-centered inline)
            ZStack {
                HStack(spacing: 7) {
                    Spacer()
                    SnapAppIcon(size: 20)
                    Text("SnapTrans")
                        .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 2) {
                    ForEach(SettingsTab.allCases) { t in
                        let sel = tab == t
                        Button {
                            withAnimation(.spring(response: 0.24, dampingFraction: 0.78)) { tab = t }
                        } label: {
                            Text(t.rawValue)
                                .font(.system(size: 12, weight: sel ? .semibold : .medium))
                                .foregroundStyle(sel ? .primary : .secondary)
                                .padding(.horizontal, 13)
                                .padding(.vertical, 5.5)
                                .background {
                                    if sel {
                                        Capsule()
                                            .fill(SnapTheme.thumbFill(scheme))
                                            .shadow(color: Color.black.opacity(scheme == .dark ? 0.24 : 0.08), radius: 2.5, y: 1)
                                            .matchedGeometryEffect(id: "st_tab", in: tabNS)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(3)
                .background(SnapTheme.trackFill(scheme), in: Capsule())
            }
            .frame(height: 36)
            .padding(.horizontal, 18)
            .padding(.top, 8)
            .padding(.bottom, 10)

            Divider().opacity(0.28)

            Group {
                switch tab {
                case .providers: providersPane
                case .general: generalPane
                case .prompts: promptsPane
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 760, height: 530)
        .background(SnapTheme.settingsCanvas(scheme))
        .onAppear {
            if selectedProviderId.isEmpty {
                selectedProviderId = state.config.providers.first?.id ?? ""
            }
            if selectedPromptId.isEmpty {
                selectedPromptId = state.config.prompts.first?.id ?? ""
            }
            axTrusted = SelectionCaptureService.isAccessibilityTrusted()
        }
    }

    // MARK: - Tab 1: Providers & Plugins

    private var providersPane: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                ScrollView {
                    LazyVStack(spacing: 3) {
                        ForEach($state.config.providers) { $provider in
                            let isSel = selectedProviderId == provider.id
                            let isHov = hoveredRowId == provider.id
                            HStack(spacing: 8) {
                                Circle()
                                    .fill(provider.enabled && provider.isConfigured ? SnapTheme.statusReady : Color.secondary.opacity(0.32))
                                    .frame(width: 6.5, height: 6.5)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(provider.name)
                                        .font(.system(size: 12.5, weight: isSel ? .semibold : .medium))
                                        .lineLimit(1)
                                    Text(provider.model.isEmpty ? provider.kind.displayName : provider.model)
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 4)
                                Toggle("", isOn: Binding(
                                    get: { provider.enabled },
                                    set: { val in
                                        provider.enabled = val
                                        state.saveConfig()
                                    }
                                ))
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .controlSize(.mini)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(
                                        isSel
                                            ? SnapTheme.cardFill(scheme)
                                            : (isHov ? SnapTheme.hoverFill(scheme) : Color.clear)
                                    )
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .strokeBorder(isSel ? SnapTheme.stroke(scheme) : Color.clear, lineWidth: 0.5)
                            )
                            .contentShape(Rectangle())
                            .onTapGesture {
                                selectedProviderId = provider.id
                                testStatusMessage = nil
                                showApiKey = false
                            }
                            .onHover { hovering in
                                if hovering { hoveredRowId = provider.id }
                                else if hoveredRowId == provider.id { hoveredRowId = nil }
                            }
                        }
                    }
                    .padding(10)
                }

                Divider().opacity(0.28)

                HStack {
                    Menu {
                        Button("OpenAI (GPT-4o-mini)") { addProviderTemplate("openai") }
                        Button("DeepSeek (deepseek-chat)") { addProviderTemplate("deepseek") }
                        Button("Anthropic Claude") { addProviderTemplate("claude") }
                        Button("Google Gemini") { addProviderTemplate("gemini") }
                        Button("Ollama 本地模型") { addProviderTemplate("ollama") }
                        Button("自定义 OpenAI 兼容网关") { addProviderTemplate("custom") }
                        Divider()
                        Button("本地 CLI / 脚本插件") { addProviderTemplate("cli") }
                    } label: {
                        Label("添加引擎 / 插件", systemImage: "plus")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(SnapTheme.accent)
                    }
                    .menuStyle(.borderlessButton)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
            }
            .frame(width: 242)

            Divider().opacity(0.28)

            if let idx = state.config.providers.firstIndex(where: { $0.id == selectedProviderId }) {
                providerDetailEditor(index: idx)
            } else {
                Text("从左侧选择一个翻译引擎或插件")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func providerDetailEditor(index idx: Int) -> some View {
        let providerBinding = $state.config.providers[idx]
        let p = state.config.providers[idx]

        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(p.name)
                            .font(.system(size: 16, weight: .bold, design: .rounded))
                        Text("可同时启用多个引擎并行流式对比，或仅保留 1 个主力模型")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if state.config.providers.count > 1 {
                        GhostIconButton(icon: "trash", tint: SnapTheme.statusError, size: 28, iconSize: 12, helpText: "删除此引擎") {
                            let removedId = p.id
                            state.config.providers.remove(at: idx)
                            selectedProviderId = state.config.providers.first?.id ?? ""
                            if removedId == testingProviderId { testingProviderId = nil }
                            state.saveConfig()
                        }
                    }
                }

                settingsCard {
                    VStack(alignment: .leading, spacing: 12) {
                        fieldRow("显示名称") {
                            TextField("例如 DeepSeek / 公司网关", text: providerBinding.name)
                                .textFieldStyle(.plain)
                                .onChange(of: state.config.providers[idx].name) { _, _ in state.saveConfig() }
                        }

                        if p.kind == .openAICompatible || p.kind == .anthropic || p.kind == .gemini {
                            Divider().opacity(0.25)
                            fieldRow("API Base URL") {
                                TextField("https://api.openai.com/v1", text: providerBinding.baseURL)
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 12.5, design: .monospaced))
                                    .onChange(of: state.config.providers[idx].baseURL) { _, _ in state.saveConfig() }
                            }

                            Divider().opacity(0.25)
                            fieldRow("API Key（本地 Ollama 可留空）") {
                                HStack(spacing: 8) {
                                    Group {
                                        if showApiKey {
                                            TextField("sk-...", text: providerBinding.apiKey)
                                        } else {
                                            SecureField("sk-...", text: providerBinding.apiKey)
                                        }
                                    }
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 12.5, design: .monospaced))
                                    .onChange(of: state.config.providers[idx].apiKey) { _, _ in state.saveConfig() }

                                    GhostIconButton(icon: showApiKey ? "eye.slash" : "eye", size: 22, iconSize: 11) {
                                        showApiKey.toggle()
                                    }
                                }
                            }

                            Divider().opacity(0.25)
                            fieldRow("模型名称 (Model)") {
                                TextField("gpt-4o-mini / deepseek-chat / claude-sonnet-4-5 / gemini-2.5-flash", text: providerBinding.model)
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 12.5, design: .monospaced))
                                    .onChange(of: state.config.providers[idx].model) { _, _ in state.saveConfig() }
                            }

                            Divider().opacity(0.25)
                            HStack(spacing: 14) {
                                Toggle("支持多模态识图直译 (Vision)", isOn: providerBinding.supportsVision)
                                    .toggleStyle(.switch)
                                    .controlSize(.small)
                                    .onChange(of: state.config.providers[idx].supportsVision) { _, _ in state.saveConfig() }
                                Spacer()
                                HStack(spacing: 6) {
                                    Text("Temp")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(.secondary)
                                    Text(String(format: "%.1f", p.temperature))
                                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                        .frame(width: 24)
                                    Slider(value: providerBinding.temperature, in: 0...1, step: 0.1)
                                        .frame(width: 82)
                                        .onChange(of: state.config.providers[idx].temperature) { _, _ in state.saveConfig() }
                                }
                            }
                        } else if p.kind == .cliScript {
                            Divider().opacity(0.25)
                            fieldRow("CLI / 脚本命令（/bin/zsh -lc 执行，stdout 实时流式输出）") {
                                TextField("例如 python3 ~/.local/bin/my_translate.py", text: providerBinding.customCommand)
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 12.5, design: .monospaced))
                                    .onChange(of: state.config.providers[idx].customCommand) { _, _ in state.saveConfig() }
                            }
                            Text("环境变量：SNAPTRANS_TEXT（同时由 stdin 传入）、SNAPTRANS_SOURCE_LANG、SNAPTRANS_TARGET_LANG、SNAPTRANS_PROMPT、SNAPTRANS_IMAGE_PATH。")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        } else if p.kind == .googleFree {
                            Divider().opacity(0.25)
                            Text("免 API Key 免费兜底引擎。配置任意大模型 API Key 后，可在左侧关掉此项获得更高准确度与流式体验。")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                // Connection Test Row
                HStack(spacing: 10) {
                    Button {
                        testingProviderId = p.id
                        testStatusMessage = nil
                        let snap = state.config.providers[idx]
                        Task {
                            let res = await state.engine.testConnection(provider: snap)
                            testingProviderId = nil
                            testStatusOk = res.ok
                            testStatusMessage = res.message
                        }
                    } label: {
                        HStack(spacing: 6) {
                            if testingProviderId == p.id {
                                ProgressView().controlSize(.mini).scaleEffect(0.68)
                            }
                            Text(testingProviderId == p.id ? "测试中…" : "测试连通性")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(SnapTheme.accent, in: Capsule())
                    }
                    .buttonStyle(TactileScaleButtonStyle(scale: 0.95))
                    .disabled(testingProviderId != nil)

                    if let msg = testStatusMessage {
                        Text(msg)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(testStatusOk ? SnapTheme.statusReady : SnapTheme.statusError)
                            .lineLimit(2)
                    }
                }
            }
            .padding(20)
        }
    }

    private func addProviderTemplate(_ preset: String) {
        let item = ConfigStore.templateProvider(for: preset)
        state.config.providers.insert(item, at: 0)
        selectedProviderId = item.id
        state.saveConfig()
    }

    private func settingsCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(15)
            .background(SnapTheme.cardFill(scheme), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .strokeBorder(SnapTheme.stroke(scheme), lineWidth: 0.5)
            )
    }

    private func fieldRow<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            content()
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(SnapTheme.wellFill(scheme), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }

    // MARK: - Tab 2: Hotkeys & General

    private var generalPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                settingsCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("全局快捷键")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.secondary)

                        hotkeyRow("截屏翻译", subtitle: "原生无声选区截图，按 Space 切窗口模式", binding: $state.config.screenshotHotkey)
                        Divider().opacity(0.25)
                        hotkeyRow("划词 / 复制翻译", subtitle: "自动取词并无痕还原剪贴板；无选中文本时翻译剪贴板", binding: $state.config.selectionHotkey)
                        Divider().opacity(0.25)
                        hotkeyRow("翻译当前剪贴板", subtitle: "直接翻译剪贴板内容（无需辅助功能权限）", binding: $state.config.clipboardHotkey)
                    }
                }

                settingsCard {
                    VStack(alignment: .leading, spacing: 11) {
                        Text("翻译行为")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.secondary)

                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("截屏翻译默认通道")
                                    .font(.system(size: 13, weight: .medium))
                                Text("极速 OCR 走 Apple 神经引擎（~100ms）；识图直译适合图表与复杂排版")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Menu {
                                ForEach(ScreenshotTranslateMode.allCases) { m in
                                    Button {
                                        state.config.screenshotMode = m
                                        state.saveConfig()
                                    } label: {
                                        if state.config.screenshotMode == m {
                                            Label(m.label, systemImage: "checkmark")
                                        } else {
                                            Text(m.label)
                                        }
                                    }
                                }
                            } label: {
                                Text(state.config.screenshotMode.shortLabel)
                                    .font(.system(size: 12, weight: .medium))
                            }
                            .menuStyle(.borderlessButton)
                            .fixedSize()
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(SnapTheme.wellFill(scheme), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }

                        Divider().opacity(0.25)

                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("智能互译语言对")
                                    .font(.system(size: 13, weight: .medium))
                                Text("检测到源文已为主目标语言时，自动翻转翻译为第二语言")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            HStack(spacing: 6) {
                                langMenu(selection: Binding(
                                    get: { state.config.primaryTargetLanguage },
                                    set: { state.config.primaryTargetLanguage = $0; state.saveConfig() }
                                ))
                                Image(systemName: "arrow.left.arrow.right")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.tertiary)
                                langMenu(selection: Binding(
                                    get: { state.config.secondaryTargetLanguage },
                                    set: { state.config.secondaryTargetLanguage = $0; state.saveConfig() }
                                ))
                            }
                        }

                        Divider().opacity(0.25)

                        LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], spacing: 10) {
                            Toggle("翻译完成自动复制结果", isOn: Binding(
                                get: { state.config.autoCopyResult },
                                set: { state.config.autoCopyResult = $0; state.saveConfig() }
                            ))
                            .toggleStyle(.switch)
                            .controlSize(.small)

                            Toggle("登录 macOS 时自启动", isOn: Binding(
                                get: { state.config.launchAtLogin },
                                set: { state.setLaunchAtLogin($0) }
                            ))
                            .toggleStyle(.switch)
                            .controlSize(.small)

                            Toggle("弹窗默认展开原文框", isOn: Binding(
                                get: { state.config.showSourceExpanded },
                                set: { state.config.showSourceExpanded = $0; state.saveConfig() }
                            ))
                            .toggleStyle(.switch)
                            .controlSize(.small)
                        }
                    }
                }

                settingsCard {
                    HStack(spacing: 12) {
                        Circle()
                            .fill(axTrusted ? SnapTheme.statusReady : SnapTheme.statusWarn)
                            .frame(width: 8, height: 8)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(axTrusted ? "辅助功能权限已授予" : "尚未授予辅助功能权限")
                                .font(.system(size: 13, weight: .semibold))
                            Text(axTrusted ? "支持任意应用划词自动取词（无痕还原剪贴板）" : "未授权时 ⌥D 直接翻译剪贴板；授权后支持划词即译")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("刷新") { axTrusted = SelectionCaptureService.isAccessibilityTrusted() }
                            .buttonStyle(.plain)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.secondary)
                        if !axTrusted {
                            Button("去系统设置授权") {
                                SelectionCaptureService.promptAccessibilityIfNeeded()
                                SelectionCaptureService.openAccessibilitySettings()
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 5)
                            .background(SnapTheme.accent, in: Capsule())
                        }
                    }
                }

                settingsCard {
                    SnapTransUpdateRow(updater: state.updater)
                }
            }
            .padding(20)
        }
    }

    private func langMenu(selection: Binding<LanguageCode>) -> some View {
        Menu {
            ForEach(LanguageCode.targetChoices) { lang in
                Button {
                    selection.wrappedValue = lang
                } label: {
                    if selection.wrappedValue == lang {
                        Label(lang.displayName, systemImage: "checkmark")
                    } else {
                        Text(lang.displayName)
                    }
                }
            }
        } label: {
            Text(selection.wrappedValue.displayName)
                .font(.system(size: 12, weight: .medium))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(SnapTheme.wellFill(scheme), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func hotkeyRow(_ title: String, subtitle: String, binding: Binding<HotkeyBinding>) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .medium))
                Text(subtitle).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer()
            HotkeyRecorderButton(binding: binding) {
                state.saveConfig()
            }
        }
    }

    // MARK: - Tab 3: Prompts

    private var promptsPane: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                ScrollView {
                    LazyVStack(spacing: 3) {
                        ForEach(state.config.prompts) { preset in
                            let isSel = selectedPromptId == preset.id
                            HStack(spacing: 8) {
                                Image(systemName: preset.icon)
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(isSel ? .primary : .secondary)
                                    .frame(width: 16)
                                Text(preset.name)
                                    .font(.system(size: 12.5, weight: isSel ? .semibold : .medium))
                                Spacer()
                                if state.config.activePromptId == preset.id {
                                    Circle()
                                        .fill(SnapTheme.accent)
                                        .frame(width: 6, height: 6)
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(isSel ? SnapTheme.cardFill(scheme) : Color.clear)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .strokeBorder(isSel ? SnapTheme.stroke(scheme) : Color.clear, lineWidth: 0.5)
                            )
                            .contentShape(Rectangle())
                            .onTapGesture { selectedPromptId = preset.id }
                        }
                    }
                    .padding(10)
                }
                Divider().opacity(0.28)
                HStack {
                    Button {
                        let p = PromptPreset(
                            name: "自定义预设",
                            icon: "sparkles",
                            systemPrompt: "Translate the user's text into {{target_lang}}. Output ONLY the translation."
                        )
                        state.config.prompts.append(p)
                        selectedPromptId = p.id
                        state.saveConfig()
                    } label: {
                        Label("新建 Prompt", systemImage: "plus")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(SnapTheme.accent)
                    }
                    .buttonStyle(.plain)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
            }
            .frame(width: 210)

            Divider().opacity(0.28)

            if let idx = state.config.prompts.firstIndex(where: { $0.id == selectedPromptId }) {
                let b = $state.config.prompts[idx]
                let preset = state.config.prompts[idx]
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text(preset.name)
                            .font(.system(size: 16, weight: .bold, design: .rounded))
                        Spacer()
                        if state.config.activePromptId != preset.id {
                            Button("设为默认") {
                                state.config.activePromptId = preset.id
                                state.saveConfig()
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(SnapTheme.accent)
                        }
                        if !preset.isBuiltIn {
                            GhostIconButton(icon: "trash", tint: SnapTheme.statusError, size: 26, iconSize: 11.5) {
                                state.config.prompts.remove(at: idx)
                                if state.config.activePromptId == preset.id {
                                    state.config.activePromptId = state.config.prompts.first?.id ?? "accurate"
                                }
                                selectedPromptId = state.config.prompts.first?.id ?? ""
                                state.saveConfig()
                            }
                        }
                    }

                    settingsCard {
                        VStack(alignment: .leading, spacing: 12) {
                            fieldRow("预设名称") {
                                TextField("名称", text: b.name)
                                    .textFieldStyle(.plain)
                                    .onChange(of: state.config.prompts[idx].name) { _, _ in state.saveConfig() }
                            }

                            VStack(alignment: .leading, spacing: 5) {
                                HStack {
                                    Text("System Prompt")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    Text("变量：{{target_lang}} / {{source_lang}}")
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundStyle(.tertiary)
                                }
                                TextEditor(text: b.systemPrompt)
                                    .font(.system(size: 12.5, design: .monospaced))
                                    .scrollContentBackground(.hidden)
                                    .background(Color.clear)
                                    .focusEffectDisabled()
                                    .padding(8)
                                    .frame(minHeight: 240, maxHeight: .infinity)
                                    .background(SnapTheme.wellFill(scheme), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                                    .onChange(of: state.config.prompts[idx].systemPrompt) { _, _ in state.saveConfig() }
                            }
                        }
                    }
                }
                .padding(20)
            }
        }
    }
}

// MARK: - Interactive Global Hotkey Recorder

private struct HotkeyRecorderButton: View {
    @Binding var binding: HotkeyBinding
    let onChanged: () -> Void

    @Environment(\.colorScheme) private var scheme
    @State private var isRecording = false
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 6) {
            Button {
                if isRecording { stopRecording() } else { startRecording() }
            } label: {
                Text(isRecording ? "请按下快捷键…" : binding.displayString)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(isRecording ? SnapTheme.accent : .primary)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                    .frame(minWidth: 88)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(isRecording ? SnapTheme.accent.opacity(0.14) : SnapTheme.wellFill(scheme))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(isRecording ? SnapTheme.accent.opacity(0.55) : SnapTheme.stroke(scheme), lineWidth: 0.6)
                    )
            }
            .buttonStyle(.plain)

            if binding.enabled {
                GhostIconButton(icon: "xmark", size: 20, iconSize: 9.5, helpText: "清除快捷键") {
                    stopRecording()
                    binding.enabled = false
                    onChanged()
                }
            }
        }
        .onDisappear { stopRecording() }
    }

    private func startRecording() {
        stopRecording()
        isRecording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 {
                stopRecording()
                return nil
            }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            var carbonMods: UInt32 = 0
            if flags.contains(.command) { carbonMods |= UInt32(cmdKey) }
            if flags.contains(.shift) { carbonMods |= UInt32(shiftKey) }
            if flags.contains(.option) { carbonMods |= UInt32(optionKey) }
            if flags.contains(.control) { carbonMods |= UInt32(controlKey) }
            guard carbonMods != 0 else { return nil }
            binding = HotkeyBinding(keyCode: UInt32(event.keyCode), modifiers: carbonMods, enabled: true)
            stopRecording()
            onChanged()
            return nil
        }
    }

    private func stopRecording() {
        isRecording = false
        if let m = monitor {
            NSEvent.removeMonitor(m)
            monitor = nil
        }
    }
}

private struct SnapTransUpdateRow: View {
    @ObservedObject var updater: MacToolsUpdater
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 7) {
                    Text("SnapTrans \(updater.currentDisplayVersion)")
                        .font(.system(size: 13, weight: .semibold))
                        .monospacedDigit()
                    if let rel = updater.status.availableRelease {
                        Text("可更新至 \(rel.displayVersion)")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(Color(red: 0.188, green: 0.820, blue: 0.345))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color(red: 0.188, green: 0.820, blue: 0.345).opacity(0.14), in: Capsule())
                    }
                }
                Text("支持应用内静默下载、SHA-256 校验与一键替换重启")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if updater.status.availableRelease != nil {
                Button("一键下载更新") {
                    updater.presentUpdateWindow()
                }
                .buttonStyle(.plain)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color(red: 0.157, green: 0.718, blue: 0.318), in: Capsule())
            } else {
                Button(updater.status == .checking ? "检查中…" : "检查更新") {
                    updater.checkForUpdates(manual: true, openWindow: true)
                }
                .buttonStyle(.plain)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.primary)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(SnapTheme.wellFill(scheme), in: Capsule())
                .disabled(updater.status.isBusy)
            }
        }
    }
}
