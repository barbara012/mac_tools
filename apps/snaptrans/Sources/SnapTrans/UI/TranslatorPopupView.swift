import AppKit
import SnapTransCore
import SwiftUI

struct TranslatorPopupView: View {
    @Bindable var state: AppState
    let onClose: () -> Void
    let onOpenSettings: () -> Void

    @Environment(\.colorScheme) private var scheme
    @State private var showSourceEditor = true

    var body: some View {
        VStack(spacing: 0) {
            // 1. Minimalist Title + Window Controls Bar
            headerBar
                .padding(.horizontal, 14)
                .padding(.top, 11)
                .padding(.bottom, 8)

            if state.needsAccessibilityHint {
                accessibilityHintStrip
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
            }

            // 2. Clean Monochrome Language & Prompt Control Strip
            controlStrip
                .padding(.horizontal, 12)
                .padding(.bottom, 9)

            Divider().opacity(0.28)

            // 3. Source + Streaming Translation Cards
            ScrollView(.vertical, showsIndicators: true) {
                VStack(spacing: 10) {
                    if showSourceEditor || state.capturedThumbnail != nil || state.isOCRRunning {
                        sourceCard
                    }
                    resultsSection
                }
                .padding(12)
            }
            .frame(maxHeight: .infinity)

            if let toast = state.toastMessage {
                Text(toast)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(SnapTheme.accent, in: Capsule())
                    .padding(.bottom, 8)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .frame(minWidth: 390, maxWidth: 760, minHeight: 270, maxHeight: 760)
        .background(SnapTheme.canvas(scheme))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(SnapTheme.stroke(scheme), lineWidth: 0.75)
        )
        .animation(.easeOut(duration: 0.16), value: state.toastMessage)
        .onAppear {
            showSourceEditor = state.config.showSourceExpanded
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 8) {
            SnapAppIcon(size: 20)

            Text(state.triggerSource.rawValue)
                .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                .foregroundStyle(.primary)

            if let ms = state.ocrElapsedMs, state.triggerSource == .screenshotOCR {
                Text("· \(ms)ms")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }

            Spacer()

            GhostIconButton(
                icon: showSourceEditor ? "rectangle.compress.vertical" : "rectangle.expand.vertical",
                helpText: showSourceEditor ? "折叠原文" : "展开原文"
            ) {
                withAnimation(.easeOut(duration: 0.15)) {
                    showSourceEditor.toggle()
                }
            }

            GhostIconButton(
                icon: state.isPinned ? "pin.fill" : "pin",
                tint: state.isPinned ? SnapTheme.accentText(scheme) : .secondary,
                helpText: state.isPinned ? "取消置顶" : "钉住窗口"
            ) {
                state.isPinned.toggle()
            }

            GhostIconButton(icon: "gearshape", helpText: "打开设置") {
                onOpenSettings()
            }

            GhostIconButton(icon: "xmark", helpText: "关闭 (Esc)") {
                onClose()
            }
        }
    }

    // MARK: - Accessibility Hint

    private var accessibilityHintStrip: some View {
        HStack(spacing: 8) {
            Image(systemName: "hand.raised")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(SnapTheme.statusWarn)
            Text("已翻译剪贴板。授予「辅助功能」即可直接划词取词。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer()
            Button("去授权") {
                SelectionCaptureService.promptAccessibilityIfNeeded()
                SelectionCaptureService.openAccessibilitySettings()
            }
            .buttonStyle(.plain)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(SnapTheme.accentText(scheme))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(SnapTheme.cardFill(scheme), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(SnapTheme.stroke(scheme), lineWidth: 0.5)
        )
    }

    // MARK: - Language & Prompt Strip

    private var sourceLanguageLabel: String {
        if state.sourceLanguageOverride == .auto {
            return state.detectedSourceLanguage == .auto
                ? "自动检测"
                : "自动 · \(state.detectedSourceLanguage.displayName)"
        }
        return state.sourceLanguageOverride.displayName
    }

    private var controlStrip: some View {
        HStack(spacing: 6) {
            // Language direction pill: Source Menu + Swap Button + Target Menu
            HStack(spacing: 4) {
                Menu {
                    Button {
                        state.setSourceLanguage(.auto)
                    } label: {
                        if state.sourceLanguageOverride == .auto {
                            Label("自动检测", systemImage: "checkmark")
                        } else {
                            Text("自动检测")
                        }
                    }
                    Divider()
                    ForEach(LanguageCode.targetChoices) { lang in
                        Button {
                            state.setSourceLanguage(lang)
                        } label: {
                            if state.sourceLanguageOverride == lang {
                                Label(lang.displayName, systemImage: "checkmark")
                            } else {
                                Text(lang.displayName)
                            }
                        }
                    }
                } label: {
                    Text(sourceLanguageLabel)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("选择源语言（默认自动检测）")

                GhostIconButton(
                    icon: "arrow.left.arrow.right",
                    size: 20,
                    iconSize: 9.5,
                    helpText: "互换源语言与目标语言"
                ) {
                    state.swapLanguages()
                }

                Menu {
                    Button {
                        state.setTargetLanguage(.auto)
                    } label: {
                        if !state.isTargetLanguageLocked {
                            Label("自动（智能互翻）", systemImage: "checkmark")
                        } else {
                            Text("自动（智能互翻）")
                        }
                    }
                    Divider()
                    ForEach(LanguageCode.targetChoices) { lang in
                        Button {
                            state.setTargetLanguage(lang)
                        } label: {
                            if state.isTargetLanguageLocked && state.selectedTargetLanguage == lang {
                                Label(lang.displayName, systemImage: "checkmark")
                            } else {
                                Text(lang.displayName)
                            }
                        }
                    }
                } label: {
                    Text(state.selectedTargetLanguage.displayName)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.primary)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("选择目标语言（支持 9 种语言互译）")
            }
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(SnapTheme.cardFill(scheme), in: Capsule())
            .overlay(Capsule().strokeBorder(SnapTheme.stroke(scheme), lineWidth: 0.5))

            // Prompt preset pill (monochrome)
            Menu {
                ForEach(state.config.prompts) { preset in
                    Button {
                        state.selectPrompt(preset.id)
                    } label: {
                        if state.config.activePromptId == preset.id {
                            Label(preset.name, systemImage: "checkmark")
                        } else {
                            Text(preset.name)
                        }
                    }
                }
            } label: {
                Text(state.activePrompt.name)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.primary)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .padding(.horizontal, 9)
            .frame(height: 26)
            .background(SnapTheme.cardFill(scheme), in: Capsule())
            .overlay(Capsule().strokeBorder(SnapTheme.stroke(scheme), lineWidth: 0.5))

            Spacer(minLength: 4)

            if state.capturedJPEGData != nil && state.hasAnyVisionProvider && state.triggerSource != .screenshotVision {
                Button {
                    state.retranslate(forceVisionDirect: true)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "eye").font(.system(size: 10, weight: .semibold))
                        Text("识图直译").font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 9)
                    .frame(height: 26)
                    .background(SnapTheme.cardFill(scheme), in: Capsule())
                    .overlay(Capsule().strokeBorder(SnapTheme.stroke(scheme), lineWidth: 0.5))
                }
                .buttonStyle(TactileScaleButtonStyle(scale: 0.95))
                .help("跳过 OCR，直接将截图发给多模态大模型翻译")
            }

            Button {
                state.retranslate(forceVisionDirect: state.triggerSource == .screenshotVision && state.sourceText.isEmpty)
            } label: {
                Text("翻译")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .frame(height: 26)
                    .background(SnapTheme.accent, in: Capsule())
            }
            .buttonStyle(TactileScaleButtonStyle(scale: 0.95))
            .help("重新翻译 (⌘↩)")
        }
    }

    // MARK: - Source Card

    private var sourceCard: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                if let thumb = state.capturedThumbnail {
                    Image(nsImage: thumb)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 40, height: 26)
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .strokeBorder(SnapTheme.stroke(scheme), lineWidth: 0.5)
                        )
                }

                Text(state.isOCRRunning ? "Apple Vision 识别中…" : "原文")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)

                if state.isOCRRunning {
                    ProgressView().controlSize(.mini).scaleEffect(0.68)
                }

                Spacer()

                if !state.sourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    GhostIconButton(
                        icon: state.isSpeaking ? "speaker.wave.2.fill" : "speaker.wave.2",
                        size: 22,
                        iconSize: 10.5,
                        helpText: "朗读原文"
                    ) {
                        state.speech.toggleSpeak(state.sourceText, language: state.detectedSourceLanguage)
                    }
                    GhostIconButton(icon: "doc.on.doc", size: 22, iconSize: 10.5, helpText: "复制原文") {
                        state.copyText(state.sourceText)
                    }
                }
            }

            if showSourceEditor && !state.isOCRRunning {
                ZStack(alignment: .topLeading) {
                    TextEditor(text: $state.sourceText)
                        .font(.system(size: 13))
                        .scrollContentBackground(.hidden)
                        .background(Color.clear)
                        .focusEffectDisabled()
                        .frame(minHeight: 44, maxHeight: 104)
                    if state.sourceText.isEmpty && state.capturedThumbnail == nil {
                        Text("输入或粘贴文本，按 ⌘↩ 翻译…")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.tertiary)
                            .padding(.top, 2)
                            .padding(.leading, 5)
                            .allowsHitTesting(false)
                    }
                }
            }
        }
        .padding(11)
        .background(SnapTheme.cardFill(scheme), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(SnapTheme.stroke(scheme), lineWidth: 0.5)
        )
    }

    // MARK: - Results

    private var resultsSection: some View {
        VStack(spacing: 10) {
            if state.engineResults.isEmpty && !state.isOCRRunning {
                VStack(spacing: 5) {
                    Text("按 ⌥S 截屏翻译，或选中文字按 ⌥D 划词翻译")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text("也可直接在上方键入文本后按 ⌘↩")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 28)
            } else {
                ForEach(state.engineResults) { res in
                    resultCard(res)
                }
            }
        }
    }

    private func resultCard(_ res: EngineResultState) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(res.providerName)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Text(res.modelLabel)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)

                if res.usedVisionDirect {
                    Text("Vision")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 1.5)
                        .background(SnapTheme.trackFill(scheme), in: Capsule())
                }

                Spacer()

                if res.isStreaming {
                    ProgressView().controlSize(.mini).scaleEffect(0.66)
                } else if let sec = res.elapsedSec {
                    Text(String(format: "%.2fs", sec))
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }

                if !res.outputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    GhostIconButton(icon: "speaker.wave.2", size: 22, iconSize: 10.5, helpText: "朗读译文") {
                        state.speech.toggleSpeak(res.outputText, language: state.selectedTargetLanguage)
                    }
                    GhostIconButton(icon: "doc.on.doc", tint: SnapTheme.accentText(scheme), size: 22, iconSize: 10.5, helpText: "复制译文 (⌘⇧C)") {
                        state.copyText(res.outputText)
                    }
                }
            }

            if let err = res.errorMessage {
                VStack(alignment: .leading, spacing: 8) {
                    Text(err)
                        .font(.system(size: 12))
                        .foregroundStyle(SnapTheme.statusError)
                        .textSelection(.enabled)
                    HStack(spacing: 8) {
                        Button("检查设置") { onOpenSettings() }
                            .buttonStyle(.plain)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(SnapTheme.accentText(scheme))
                        Button("重试") { state.retranslate(forceVisionDirect: res.usedVisionDirect) }
                            .buttonStyle(.plain)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                }
            } else if res.outputText.isEmpty && res.isStreaming {
                Text("正在流式生成译文…")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.tertiary)
                    .padding(.vertical, 4)
            } else {
                Text(res.outputText + (res.isStreaming ? " ▍" : ""))
                    .font(.system(size: 14, weight: .regular))
                    .lineSpacing(5)
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(12)
        .background(SnapTheme.cardFill(scheme), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(SnapTheme.stroke(scheme), lineWidth: 0.5)
        )
    }
}
