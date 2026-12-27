import SnapTransCore
import SwiftUI

struct MenuBarView: View {
    @Bindable var state: AppState
    let onClosePopover: () -> Void
    let onOpenSettings: () -> Void
    let onQuit: () -> Void

    @Environment(\.colorScheme) private var scheme
    @State private var hoveredAction: String? = nil
    @State private var hoveredFooter: String? = nil
    @Namespace private var promptNS

    private func shortPromptTitle(_ preset: PromptPreset) -> String {
        switch preset.id {
        case "accurate": return "精准"
        case "tech": return "技术"
        case "polish": return "润色"
        case "dictionary": return "词典"
        default: return String(preset.name.prefix(3))
        }
    }

    var body: some View {
        VStack(spacing: 10) {
            // 1. Clean Header Row on Opaque Canvas
            HStack(spacing: 9) {
                SnapAppIcon(size: 30)

                VStack(alignment: .leading, spacing: 1.5) {
                    Text("SnapTrans")
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundStyle(.primary)

                    Menu {
                        ForEach(state.config.providers) { p in
                            Button {
                                switchSingleProvider(p.id)
                            } label: {
                                let active = state.activeProviders.contains(where: { $0.id == p.id })
                                if active {
                                    Label(p.name, systemImage: "checkmark")
                                } else {
                                    Text(p.name)
                                }
                            }
                            .disabled(!p.isConfigured)
                        }
                        Divider()
                        Button("配置引擎与 API Key…") {
                            onClosePopover()
                            onOpenSettings()
                        }
                    } label: {
                        HStack(spacing: 4.5) {
                            Circle()
                                .fill(SnapTheme.statusReady)
                                .frame(width: 5.5, height: 5.5)
                            Text(activeEngineSummary)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }

                Spacer(minLength: 6)

                // Screenshot mode quick toggle pill
                Button {
                    state.config.screenshotMode = (state.config.screenshotMode == .visionOCRThenLLM)
                        ? .multimodalDirect
                        : .visionOCRThenLLM
                    state.saveConfig()
                } label: {
                    Text(state.config.screenshotMode == .visionOCRThenLLM ? "OCR" : "Vision")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.primary.opacity(0.8))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(SnapTheme.cardFill(scheme)))
                        .overlay(Capsule().strokeBorder(SnapTheme.stroke(scheme), lineWidth: 0.5))
                }
                .buttonStyle(TactileScaleButtonStyle(scale: 0.94))
                .help(state.config.screenshotMode == .visionOCRThenLLM
                      ? "当前截屏使用 Apple Vision OCR（点击切为多模态识图直译）"
                      : "当前截屏使用多模态识图直译（点击切为 Apple Vision OCR）")
            }
            .padding(.horizontal, 2)

            // 2. Sculpted Opaque Actions Card (High-Legibility Light & Pro Dark)
            VStack(spacing: 2) {
                menuActionRow(
                    id: "shot",
                    icon: "viewfinder",
                    title: "截屏翻译",
                    shortcut: state.config.screenshotHotkey.displayString
                ) {
                    onClosePopover()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                        state.triggerScreenshotTranslate()
                    }
                }

                menuActionRow(
                    id: "sel",
                    icon: "character.cursor.ibeam",
                    title: "划词 / 复制翻译",
                    shortcut: state.config.selectionHotkey.displayString
                ) {
                    onClosePopover()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                        state.triggerSelectionTranslate()
                    }
                }

                menuActionRow(
                    id: "clip",
                    icon: "doc.on.clipboard",
                    title: "翻译剪贴板",
                    shortcut: state.config.clipboardHotkey.displayString
                ) {
                    onClosePopover()
                    state.triggerClipboardTranslate()
                }

                menuActionRow(
                    id: "manual",
                    icon: "square.and.pencil",
                    title: "输入翻译…",
                    shortcut: ""
                ) {
                    onClosePopover()
                    state.openManualInput()
                }
            }
            .padding(5)
            .snapCard(cornerRadius: 12)

            // 3. Single-Row Native Segmented Capsule for Prompt Preset
            HStack(spacing: 2) {
                ForEach(state.config.prompts.prefix(4)) { preset in
                    let sel = state.config.activePromptId == preset.id
                    Button {
                        withAnimation(.spring(response: 0.24, dampingFraction: 0.78)) {
                            state.selectPrompt(preset.id)
                        }
                    } label: {
                        Text(shortPromptTitle(preset))
                            .font(.system(size: 11.5, weight: sel ? .semibold : .medium))
                            .foregroundStyle(sel ? .primary : .secondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5.5)
                            .background {
                                if sel {
                                    Capsule()
                                        .fill(SnapTheme.thumbFill(scheme))
                                        .shadow(
                                            color: Color.black.opacity(scheme == .dark ? 0.22 : 0.07),
                                            radius: 2,
                                            y: 1
                                        )
                                        .matchedGeometryEffect(id: "prompt_pill", in: promptNS)
                                }
                            }
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(Capsule().fill(SnapTheme.trackFill(scheme)))

            // 4. Clean Action Footer
            HStack(spacing: 6) {
                Button {
                    onClosePopover()
                    onOpenSettings()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "gearshape")
                            .font(.system(size: 11.5, weight: .medium))
                        Text("设置…")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(hoveredFooter == "settings" ? SnapTheme.hoverFill(scheme) : Color.clear)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hoveredFooter = $0 ? "settings" : (hoveredFooter == "settings" ? nil : hoveredFooter) }

                Spacer(minLength: 4)

                SnapTransUpdatePill(updater: state.updater) {
                    onClosePopover()
                    state.updater.presentUpdateWindow()
                }

                Button {
                    onQuit()
                } label: {
                    Text("退出")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(hoveredFooter == "quit" ? SnapTheme.errorText(scheme) : .secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(hoveredFooter == "quit" ? SnapTheme.statusError.opacity(0.12) : Color.clear)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hoveredFooter = $0 ? "quit" : (hoveredFooter == "quit" ? nil : hoveredFooter) }
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .frame(width: 280)
        .background(SnapTheme.canvas(scheme).ignoresSafeArea())
    }

    private var activeEngineSummary: String {
        let names = state.activeProviders.map(\.name)
        if names.count == 1 { return names[0] }
        if names.isEmpty { return "未配置引擎" }
        return "\(names[0]) +\(names.count - 1)"
    }

    private func switchSingleProvider(_ id: String) {
        for i in state.config.providers.indices {
            state.config.providers[i].enabled = (state.config.providers[i].id == id)
        }
        state.saveConfig()
    }

    private func menuActionRow(
        id: String,
        icon: String,
        title: String,
        shortcut: String,
        action: @escaping () -> Void
    ) -> some View {
        let isHover = hoveredAction == id
        return Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isHover ? .primary : .secondary)
                    .frame(width: 18, alignment: .center)

                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.primary)

                Spacer(minLength: 8)

                if !shortcut.isEmpty && shortcut != "未设置" {
                    KeycapBadge(text: shortcut)
                }
            }
            .padding(.horizontal, 9)
            .frame(height: 32)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isHover ? SnapTheme.hoverFill(scheme) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering {
                hoveredAction = id
            } else if hoveredAction == id {
                hoveredAction = nil
            }
        }
    }
}

private struct SnapTransUpdatePill: View {
    @Environment(\.colorScheme) private var scheme
    @ObservedObject var updater: MacToolsUpdater
    let onTap: () -> Void

    var body: some View {
        if let release = updater.status.availableRelease {
            Button(action: onTap) {
                HStack(spacing: 4.5) {
                    Circle()
                        .fill(SnapTheme.statusReady)
                        .frame(width: 5.5, height: 5.5)
                    Text("更新 v\(release.version)")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(SnapTheme.accentText(scheme))
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(
                    Capsule().fill(SnapTheme.statusReady.opacity(scheme == .dark ? 0.16 : 0.13))
                )
            }
            .buttonStyle(TactileScaleButtonStyle(scale: 0.94))
            .help("发现新版本 \(release.displayVersion)，点击一键下载替换")
        }
    }
}
