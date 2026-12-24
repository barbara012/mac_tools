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
            topHeaderBar
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 9)

            if state.needsAccessibilityHint {
                accessibilityHintStrip
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
            }

            controlBar
                .padding(.horizontal, 12)
                .padding(.bottom, 9)

            Divider().opacity(0.28)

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
                    .background(SnapTheme.accentBlue, in: Capsule())
                    .padding(.bottom, 8)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .frame(minWidth: 390, maxWidth: 780, minHeight: 280, maxHeight: 780)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(SnapTheme.surface(scheme))
        )
        .glassSurface(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(SnapTheme.hairline(scheme), lineWidth: 0.8)
        )
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .animation(.easeOut(duration: 0.16), value: state.toastMessage)
        .onAppear {
            showSourceEditor = state.config.showSourceExpanded
        }
    }

    // MARK: - Top Bar

    private var topHeaderBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: iconForTrigger)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(SnapTheme.accentBlue)
                Text(triggerBadgeLabel)
                    .font(.system(size: 11.5, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(SnapTheme.accentBlue.opacity(0.14), in: Capsule())

            if let ms = state.ocrElapsedMs, state.triggerSource == .screenshotOCR {
                Text("OCR \(ms)ms")
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(SnapTheme.pill(scheme), in: Capsule())
            }

            Spacer()

            // Quick re-trigger screenshot or toggle source collapse
            headerIconBtn(showSourceEditor ? "rectangle.compress.vertical" : "rectangle.expand.vertical", help: showSourceEditor ? "折叠原文" : "展开原文") {
                withAnimation(.easeOut(duration: 0.15)) {
                    showSourceEditor.toggle()
                }
            }

            headerIconBtn(state.isPinned ? "pin.fill" : "pin", tint: state.isPinned ? SnapTheme.accentOrange : .secondary, help: state.isPinned ? "取消置顶" : "钉住窗口") {
                state.isPinned.toggle()
            }

            headerIconBtn("gearshape", help: "打开设置") {
                onOpenSettings()
            }

            headerIconBtn("xmark", help: "关闭 (Esc)") {
                onClose()
            }
        }
    }

    private func headerIconBtn(_ icon: String, tint: Color = .secondary, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 24, height: 24)
                .background(SnapTheme.pill(scheme), in: Circle())
        }
        .buttonStyle(TactileScaleButtonStyle(scale: 0.88))
        .help(help)
    }

    private var iconForTrigger: String {
        switch state.triggerSource {
        case .screenshotOCR: return "text.viewfinder"
        case .screenshotVision: return "eye.fill"
        case .selection: return "text.cursor"
        case .clipboard: return "doc.on.clipboard"
        case .manual: return "keyboard"
        }
    }

    private var triggerBadgeLabel: String {
        state.triggerSource.rawValue
    }

    // MARK: - Accessibility Hint Strip

    private var accessibilityHintStrip: some View {
        HStack(spacing: 8) {
            Image(systemName: "hand.raised.fill")
                .font(.system(size: 11))
                .foregroundStyle(SnapTheme.accentOrange)
            Text("当前已翻译剪贴板。授予「辅助功能」权限即可实现划词自动取词。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer()
            Button("去授权") {
                SelectionCaptureService.promptAccessibilityIfNeeded()
                SelectionCaptureService.openAccessibilitySettings()
            }
            .buttonStyle(.plain)
            .font(.system(size: 10.5, weight: .bold))
            .foregroundStyle(SnapTheme.accentOrange)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(SnapTheme.accentOrange.opacity(0.16), in: Capsule())
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(SnapTheme.accentOrange.opacity(0.11), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    // MARK: - Language & Prompt Control Strip

    private var controlBar: some View {
        HStack(spacing: 6) {
            // Source -> Target Language Selector
            HStack(spacing: 5) {
                Text(state.detectedSourceLanguage.displayName)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                Image(systemName: "arrow.right")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(.tertiary)
                Menu {
                    ForEach(LanguageCode.targetChoices) { lang in
                        Button {
                            state.setTargetLanguage(lang)
                        } label: {
                            if state.selectedTargetLanguage == lang {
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
            }
            .padding(.horizontal, 9)
            .frame(height: 27)
            .background(SnapTheme.recessed(scheme), in: Capsule())

            // Prompt Preset Selector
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
                HStack(spacing: 4) {
                    Image(systemName: state.activePrompt.icon)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(SnapTheme.accentPurple)
                    Text(state.activePrompt.name)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.primary)
                }
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .padding(.horizontal, 9)
            .frame(height: 27)
            .background(SnapTheme.recessed(scheme), in: Capsule())

            Spacer(minLength: 4)

            // One-click Multimodal Vision Re-translate when screenshot exists
            if state.capturedJPEGData != nil && state.hasAnyVisionProvider && state.triggerSource != .screenshotVision {
                Button {
                    state.retranslate(forceVisionDirect: true)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "eye.fill").font(.system(size: 10, weight: .bold))
                        Text("识图直译").font(.system(size: 11, weight: .bold))
                    }
                    .foregroundStyle(SnapTheme.accentCyan)
                    .padding(.horizontal, 9)
                    .frame(height: 27)
                    .background(SnapTheme.accentCyan.opacity(0.15), in: Capsule())
                }
                .buttonStyle(TactileScaleButtonStyle(scale: 0.94))
                .help("跳过 OCR，直接将截图发给多模态大模型翻译（适合图表/公式/复杂排版）")
            }

            // Re-translate button (Cmd+Return)
            Button {
                state.retranslate(forceVisionDirect: state.triggerSource == .screenshotVision && state.sourceText.isEmpty)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.clockwise").font(.system(size: 10, weight: .bold))
                    Text("翻译").font(.system(size: 11, weight: .bold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .frame(height: 27)
                .background(SnapTheme.primaryGradient, in: Capsule())
            }
            .buttonStyle(TactileScaleButtonStyle(scale: 0.94))
            .help("重新翻译 (⌘↩)")
        }
    }

    // MARK: - Source Text / Screenshot Thumbnail Card

    private var sourceCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if let thumb = state.capturedThumbnail {
                    Image(nsImage: thumb)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 44, height: 30)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(SnapTheme.hairline(scheme), lineWidth: 0.6)
                        )
                }

                Text(state.isOCRRunning ? "Apple Vision 神经引擎识别中…" : "原文")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.secondary)

                if state.isOCRRunning {
                    ProgressView().controlSize(.mini).scaleEffect(0.7)
                }

                Spacer()

                if !state.sourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button {
                        state.speech.toggleSpeak(state.sourceText, language: state.detectedSourceLanguage)
                    } label: {
                        Image(systemName: state.isSpeaking ? "speaker.wave.2.fill" : "speaker.wave.2")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("朗读原文")

                    Button {
                        state.copyText(state.sourceText)
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("复制原文")
                }
            }

            if showSourceEditor && !state.isOCRRunning {
                ZStack(alignment: .topLeading) {
                    TextEditor(text: $state.sourceText)
                        .font(.system(size: 13))
                        .scrollContentBackground(.hidden)
                        .background(Color.clear)
                        .focusEffectDisabled()
                        .frame(minHeight: 46, maxHeight: 110)
                    if state.sourceText.isEmpty && state.capturedThumbnail == nil {
                        Text("输入或粘贴要翻译的文本，按 ⌘↩ 翻译…")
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
        .background(SnapTheme.recessed(scheme), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: - Streaming Translation Results

    private var resultsSection: some View {
        VStack(spacing: 10) {
            if state.engineResults.isEmpty && !state.isOCRRunning {
                VStack(spacing: 6) {
                    Text("按 ⌥S 截屏翻译，或选中文字按 ⌥D 复制翻译")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text("也可以直接在上方输入框键入内容后按 ⌘↩")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 26)
            } else {
                ForEach(state.engineResults) { res in
                    resultCard(res)
                }
            }
        }
    }

    private func resultCard(_ res: EngineResultState) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Text(res.badgeText)
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(SnapTheme.accentBlue)
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 2)
                    .background(SnapTheme.accentBlue.opacity(0.15), in: Capsule())

                Text(res.providerName)
                    .font(.system(size: 12, weight: .bold))
                    .lineLimit(1)

                Text(res.modelLabel)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)

                if res.usedVisionDirect {
                    Text("Vision")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(SnapTheme.accentCyan)
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 1.5)
                        .background(SnapTheme.accentCyan.opacity(0.15), in: Capsule())
                }

                Spacer()

                if res.isStreaming {
                    ProgressView().controlSize(.mini).scaleEffect(0.68)
                } else if let sec = res.elapsedSec {
                    Text(String(format: "%.2fs", sec))
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }

                if !res.outputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button {
                        state.speech.toggleSpeak(res.outputText, language: state.selectedTargetLanguage)
                    } label: {
                        Image(systemName: "speaker.wave.2")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("朗读译文")

                    Button {
                        state.copyText(res.outputText)
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "doc.on.doc").font(.system(size: 10, weight: .semibold))
                            Text("复制").font(.system(size: 10.5, weight: .semibold))
                        }
                        .foregroundStyle(SnapTheme.accentBlue)
                        .padding(.horizontal, 7.5)
                        .padding(.vertical, 3)
                        .background(SnapTheme.accentBlue.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(TactileScaleButtonStyle(scale: 0.92))
                    .help("复制译文 (⌘⇧C)")
                }
            }

            if let err = res.errorMessage {
                VStack(alignment: .leading, spacing: 6) {
                    Text(err)
                        .font(.system(size: 12))
                        .foregroundStyle(SnapTheme.accentRed)
                        .textSelection(.enabled)
                    HStack(spacing: 8) {
                        Button("检查引擎设置") { onOpenSettings() }
                            .buttonStyle(.plain)
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(SnapTheme.accentBlue)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(SnapTheme.accentBlue.opacity(0.14), in: Capsule())
                        Button("重试") { state.retranslate(forceVisionDirect: res.usedVisionDirect) }
                            .buttonStyle(.plain)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(SnapTheme.pill(scheme), in: Capsule())
                    }
                }
            } else if res.outputText.isEmpty && res.isStreaming {
                Text("正在流式生成译文…")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.tertiary)
                    .padding(.vertical, 4)
            } else {
                Text(res.outputText + (res.isStreaming ? " ▍" : ""))
                    .font(.system(size: 13.5, weight: .regular))
                    .lineSpacing(4)
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(12)
        .background(SnapTheme.recessed(scheme), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
