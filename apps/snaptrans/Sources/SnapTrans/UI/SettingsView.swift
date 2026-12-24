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
    @State private var showApiKey = false
    @State private var testingProviderId: String? = nil
    @State private var testStatusMessage: String? = nil
    @State private var testStatusOk: Bool = true
    @State private var axTrusted = SelectionCaptureService.isAccessibilityTrusted()
    @Namespace private var tabNS

    var body: some View {
        VStack(spacing: 0) {
            // Top Segmented Bar
            HStack {
                HStack(spacing: 8) {
                    Image(systemName: "text.viewfinder")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 28, height: 28)
                        .background(SnapTheme.primaryGradient, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    Text("SnapTrans 设置")
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                }

                Spacer()

                HStack(spacing: 2) {
                    ForEach(SettingsTab.allCases) { t in
                        let sel = tab == t
                        Button {
                            withAnimation(.spring(response: 0.24, dampingFraction: 0.78)) { tab = t }
                        } label: {
                            Text(t.rawValue)
                                .font(.system(size: 12, weight: sel ? .bold : .medium))
                                .foregroundStyle(sel ? .primary : .secondary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background {
                                    if sel {
                                        Capsule()
                                            .fill(scheme == .dark ? Color.white.opacity(0.16) : Color.white)
                                            .matchedGeometryEffect(id: "st_tab", in: tabNS)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(3)
                .background(SnapTheme.recessed(scheme), in: Capsule())
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            Divider().opacity(0.3)

            Group {
                switch tab {
                case .providers: providersPane
                case .general: generalPane
                case .prompts: promptsPane
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 760, height: 540)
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
            // Left Sidebar List
            VStack(spacing: 0) {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach($state.config.providers) { $provider in
                            let isSel = selectedProviderId == provider.id
                            HStack(spacing: 8) {
                                Circle()
                                    .fill(provider.enabled && provider.isConfigured ? SnapTheme.accentGreen : Color.secondary.opacity(0.35))
                                    .frame(width: 7, height: 7)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(provider.name)
                                        .font(.system(size: 12.5, weight: isSel ? .bold : .medium))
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
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(isSel ? SnapTheme.accentBlue.opacity(scheme == .dark ? 0.22 : 0.12) : Color.clear)
                            )
                            .contentShape(Rectangle())
                            .onTapGesture {
                                selectedProviderId = provider.id
                                testStatusMessage = nil
                                showApiKey = false
                            }
                        }
                    }
                    .padding(10)
                }

                Divider().opacity(0.3)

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
                            .foregroundStyle(SnapTheme.accentBlue)
                    }
                    .menuStyle(.borderlessButton)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
            }
            .frame(width: 245)

            Divider().opacity(0.3)

            // Right Detail Editor
            if let idx = state.config.providers.firstIndex(where: { $0.id == selectedProviderId }) {
                providerDetailEditor(index: idx)
            } else {
                VStack {
                    Text("从左侧选择一个翻译引擎或插件")
                        .foregroundStyle(.secondary)
                }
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
                            .font(.system(size: 17, weight: .bold, design: .rounded))
                        Text("可同时启用多个引擎进行并行流式对比翻译，或仅启用 1 个主力模型追求极致速度")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if state.config.providers.count > 1 {
                        Button {
                            let removedId = p.id
                            state.config.providers.remove(at: idx)
                            selectedProviderId = state.config.providers.first?.id ?? ""
                            if removedId == testingProviderId { testingProviderId = nil }
                            state.saveConfig()
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(SnapTheme.accentRed)
                                .frame(width: 28, height: 28)
                                .background(SnapTheme.accentRed.opacity(0.14), in: Circle())
                        }
                        .buttonStyle(.plain)
                        .help("删除此引擎")
                    }
                }

                fieldGroup("显示名称") {
                    TextField("例如 DeepSeek / 公司网关", text: providerBinding.name)
                        .textFieldStyle(.plain)
                        .onChange(of: state.config.providers[idx].name) { _, _ in state.saveConfig() }
                }

                if p.kind == .openAICompatible || p.kind == .anthropic || p.kind == .gemini {
                    fieldGroup("API Base URL") {
                        TextField("https://api.openai.com/v1", text: providerBinding.baseURL)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5, design: .monospaced))
                            .onChange(of: state.config.providers[idx].baseURL) { _, _ in state.saveConfig() }
                    }

                    fieldGroup("API Key（本地 Ollama 可留空）") {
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

                            Button {
                                showApiKey.toggle()
                            } label: {
                                Image(systemName: showApiKey ? "eye.slash" : "eye")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    fieldGroup("模型名称 (Model)") {
                        TextField("gpt-4o-mini / deepseek-chat / claude-sonnet-4-5 / gemini-2.5-flash", text: providerBinding.model)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5, design: .monospaced))
                            .onChange(of: state.config.providers[idx].model) { _, _ in state.saveConfig() }
                    }

                    HStack(spacing: 16) {
                        Toggle("支持多模态识图直译 (Vision)", isOn: providerBinding.supportsVision)
                            .toggleStyle(.switch)
                            .onChange(of: state.config.providers[idx].supportsVision) { _, _ in state.saveConfig() }
                        Spacer()
                        HStack(spacing: 6) {
                            Text("Temperature")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                            Text(String(format: "%.1f", p.temperature))
                                .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                                .frame(width: 28)
                            Slider(value: providerBinding.temperature, in: 0...1, step: 0.1)
                                .frame(width: 90)
                                .onChange(of: state.config.providers[idx].temperature) { _, _ in state.saveConfig() }
                        }
                    }
                    .padding(12)
                    .background(SnapTheme.recessed(scheme), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                } else if p.kind == .cliScript {
                    fieldGroup("CLI / 脚本命令（通过 /bin/zsh -lc 执行，stdout 实时流式输出）") {
                        TextField("例如 python3 ~/.local/bin/my_translate.py", text: providerBinding.customCommand)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5, design: .monospaced))
                            .onChange(of: state.config.providers[idx].customCommand) { _, _ in state.saveConfig() }
                    }
                    Text("可用环境变量：SNAPTRANS_TEXT（同时通过 stdin 传入）、SNAPTRANS_SOURCE_LANG、SNAPTRANS_TARGET_LANG、SNAPTRANS_PROMPT、SNAPTRANS_IMAGE_PATH（识图模式临时 JPEG 路径）。")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                } else if p.kind == .googleFree {
                    Text("免 API Key 免费兜底引擎，开箱即用。如需更高准确度、技术文档翻译或流式体验，建议启用任意大模型引擎后关闭此项。")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .padding(12)
                        .background(SnapTheme.recessed(scheme), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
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
                        HStack(spacing: 5) {
                            if testingProviderId == p.id {
                                ProgressView().controlSize(.mini).scaleEffect(0.7)
                            } else {
                                Image(systemName: "bolt.fill").font(.system(size: 11, weight: .bold))
                            }
                            Text(testingProviderId == p.id ? "测试中…" : "测试连通性与首字延迟")
                                .font(.system(size: 12, weight: .bold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7.5)
                        .background(SnapTheme.primaryGradient, in: Capsule())
                    }
                    .buttonStyle(TactileScaleButtonStyle(scale: 0.95))
                    .disabled(testingProviderId != nil)

                    if let msg = testStatusMessage {
                        Text(msg)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(testStatusOk ? SnapTheme.accentGreen : SnapTheme.accentRed)
                            .lineLimit(2)
                    }
                }
                .padding(.top, 4)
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

    private func fieldGroup<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.secondary)
            content()
                .padding(.horizontal, 11)
                .padding(.vertical, 8)
                .background(SnapTheme.recessed(scheme), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    // MARK: - Tab 2: Hotkeys & General Preferences

    private var generalPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Hotkeys Section
                VStack(alignment: .leading, spacing: 11) {
                    Text("全局快捷键（点击右侧按键盒即可录制新快捷键）")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(.secondary)

                    hotkeyRow("截屏翻译", subtitle: "原生交互选区截图，按 Space 可切窗口截屏", binding: $state.config.screenshotHotkey)
                    Divider().opacity(0.3)
                    hotkeyRow("划词 / 复制翻译", subtitle: "自动取词并无痕还原剪贴板；未选中文本时直接翻译剪贴板", binding: $state.config.selectionHotkey)
                    Divider().opacity(0.3)
                    hotkeyRow("翻译当前剪贴板", subtitle: "跳过取词，直接翻译剪贴板内容（零权限）", binding: $state.config.clipboardHotkey)
                }
                .padding(16)
                .background(SnapTheme.recessed(scheme), in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                // Screenshot & Language Preferences
                VStack(alignment: .leading, spacing: 12) {
                    Text("翻译行为")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(.secondary)

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("截屏翻译默认通道")
                                .font(.system(size: 13, weight: .semibold))
                            Text("极速 OCR 走 Apple 神经引擎（~100ms）；识图直译适合图表/公式/复杂排版")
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
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(SnapTheme.pill(scheme), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }

                    Divider().opacity(0.3)

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("智能互译目标语言")
                                .font(.system(size: 13, weight: .semibold))
                            Text("检测到源文已为主目标语言时，自动翻转翻译为第二目标语言")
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
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.secondary)
                            langMenu(selection: Binding(
                                get: { state.config.secondaryTargetLanguage },
                                set: { state.config.secondaryTargetLanguage = $0; state.saveConfig() }
                            ))
                        }
                    }

                    Divider().opacity(0.3)

                    LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], spacing: 10) {
                        Toggle("翻译完成自动复制结果", isOn: Binding(
                            get: { state.config.autoCopyResult },
                            set: { state.config.autoCopyResult = $0; state.saveConfig() }
                        ))
                        .toggleStyle(.switch)

                        Toggle("登录 macOS 时自启动", isOn: Binding(
                            get: { state.config.launchAtLogin },
                            set: { state.setLaunchAtLogin($0) }
                        ))
                        .toggleStyle(.switch)

                        Toggle("弹窗默认展开原文框", isOn: Binding(
                            get: { state.config.showSourceExpanded },
                            set: { state.config.showSourceExpanded = $0; state.saveConfig() }
                        ))
                        .toggleStyle(.switch)
                    }
                }
                .padding(16)
                .background(SnapTheme.recessed(scheme), in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                // Permissions Status
                HStack(spacing: 12) {
                    Image(systemName: axTrusted ? "checkmark.shield.fill" : "exclamationmark.shield.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(axTrusted ? SnapTheme.accentGreen : SnapTheme.accentOrange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(axTrusted ? "辅助功能权限已授予" : "尚未授予辅助功能权限")
                            .font(.system(size: 13, weight: .bold))
                        Text(axTrusted ? "支持划词自动取词（无痕还原剪贴板）" : "未授权时 ⌥D 会直接翻译剪贴板；授权后支持任意应用划词即译")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("刷新") { axTrusted = SelectionCaptureService.isAccessibilityTrusted() }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(SnapTheme.pill(scheme), in: Capsule())
                    if !axTrusted {
                        Button("去系统设置授权") {
                            SelectionCaptureService.promptAccessibilityIfNeeded()
                            SelectionCaptureService.openAccessibilitySettings()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5.5)
                        .background(SnapTheme.accentOrange, in: Capsule())
                    }
                }
                .padding(16)
                .background(SnapTheme.recessed(scheme), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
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
                .font(.system(size: 12, weight: .semibold))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .padding(.horizontal, 10)
        .padding(.vertical, 5.5)
        .background(SnapTheme.pill(scheme), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func hotkeyRow(_ title: String, subtitle: String, binding: Binding<HotkeyBinding>) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(subtitle).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer()
            HotkeyRecorderButton(binding: binding) {
                state.saveConfig()
            }
        }
    }

    // MARK: - Tab 3: Prompt Presets

    private var promptsPane: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(state.config.prompts) { preset in
                            let isSel = selectedPromptId == preset.id
                            HStack(spacing: 8) {
                                Image(systemName: preset.icon)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(isSel ? SnapTheme.accentBlue : .secondary)
                                Text(preset.name)
                                    .font(.system(size: 12.5, weight: isSel ? .bold : .medium))
                                Spacer()
                                if state.config.activePromptId == preset.id {
                                    Text("默认")
                                        .font(.system(size: 9.5, weight: .bold))
                                        .foregroundStyle(SnapTheme.accentGreen)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(SnapTheme.accentGreen.opacity(0.14), in: Capsule())
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(isSel ? SnapTheme.accentBlue.opacity(scheme == .dark ? 0.22 : 0.12) : Color.clear)
                            )
                            .contentShape(Rectangle())
                            .onTapGesture { selectedPromptId = preset.id }
                        }
                    }
                    .padding(10)
                }
                Divider().opacity(0.3)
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
                            .foregroundStyle(SnapTheme.accentBlue)
                    }
                    .buttonStyle(.plain)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
            }
            .frame(width: 210)

            Divider().opacity(0.3)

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
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundStyle(SnapTheme.accentBlue)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(SnapTheme.accentBlue.opacity(0.14), in: Capsule())
                        }
                        if !preset.isBuiltIn {
                            Button {
                                state.config.prompts.remove(at: idx)
                                if state.config.activePromptId == preset.id {
                                    state.config.activePromptId = state.config.prompts.first?.id ?? "accurate"
                                }
                                selectedPromptId = state.config.prompts.first?.id ?? ""
                                state.saveConfig()
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 12))
                                    .foregroundStyle(SnapTheme.accentRed)
                                    .frame(width: 26, height: 26)
                                    .background(SnapTheme.accentRed.opacity(0.14), in: Circle())
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    fieldGroup("预设名称") {
                        TextField("名称", text: b.name)
                            .textFieldStyle(.plain)
                            .onChange(of: state.config.prompts[idx].name) { _, _ in state.saveConfig() }
                    }

                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text("System Prompt")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("支持变量：{{target_lang}} / {{source_lang}}")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.tertiary)
                        }
                        TextEditor(text: b.systemPrompt)
                            .font(.system(size: 12.5, design: .monospaced))
                            .scrollContentBackground(.hidden)
                            .background(Color.clear)
                            .focusEffectDisabled()
                            .padding(8)
                            .frame(maxHeight: .infinity)
                            .background(SnapTheme.recessed(scheme), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .onChange(of: state.config.prompts[idx].systemPrompt) { _, _ in state.saveConfig() }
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
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .foregroundStyle(isRecording ? SnapTheme.accentBlue : .primary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .frame(minWidth: 96)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(isRecording ? SnapTheme.accentBlue.opacity(0.18) : SnapTheme.pill(scheme))
                    )
            }
            .buttonStyle(.plain)

            if binding.enabled {
                Button {
                    stopRecording()
                    binding.enabled = false
                    onChanged()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("清除快捷键")
            }
        }
        .onDisappear { stopRecording() }
    }

    private func startRecording() {
        stopRecording()
        isRecording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { // Escape cancels recording
                stopRecording()
                return nil
            }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            var carbonMods: UInt32 = 0
            if flags.contains(.command) { carbonMods |= UInt32(cmdKey) }
            if flags.contains(.shift) { carbonMods |= UInt32(shiftKey) }
            if flags.contains(.option) { carbonMods |= UInt32(optionKey) }
            if flags.contains(.control) { carbonMods |= UInt32(controlKey) }
            // Require at least one modifier key for a global hotkey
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
