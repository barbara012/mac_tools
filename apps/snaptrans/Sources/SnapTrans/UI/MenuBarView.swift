import SnapTransCore
import SwiftUI

struct MenuBarView: View {
    @Bindable var state: AppState
    let onClosePopover: () -> Void
    let onOpenSettings: () -> Void
    let onQuit: () -> Void

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 8) {
                Image(systemName: "text.viewfinder")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 28, height: 28)
                    .background(SnapTheme.primaryGradient, in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                VStack(alignment: .leading, spacing: 1) {
                    Text("SnapTrans")
                        .font(.system(size: 13.5, weight: .bold, design: .rounded))
                    Text("\(state.activeProviders.map(\.name).joined(separator: " · "))")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.top, 11)
            .padding(.bottom, 9)

            Divider().opacity(0.3)

            // Primary Two Core Actions
            VStack(spacing: 4) {
                actionRow(
                    icon: "text.viewfinder",
                    tint: SnapTheme.accentBlue,
                    title: "截屏翻译",
                    shortcut: state.config.screenshotHotkey.displayString
                ) {
                    onClosePopover()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                        state.triggerScreenshotTranslate()
                    }
                }

                actionRow(
                    icon: "text.cursor",
                    tint: SnapTheme.accentGreen,
                    title: "划词 / 复制翻译",
                    shortcut: state.config.selectionHotkey.displayString
                ) {
                    onClosePopover()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                        state.triggerSelectionTranslate()
                    }
                }

                actionRow(
                    icon: "doc.on.clipboard",
                    tint: SnapTheme.accentPurple,
                    title: "翻译当前剪贴板",
                    shortcut: state.config.clipboardHotkey.displayString
                ) {
                    onClosePopover()
                    state.triggerClipboardTranslate()
                }

                actionRow(
                    icon: "keyboard",
                    tint: SnapTheme.accentOrange,
                    title: "手动输入翻译",
                    shortcut: ""
                ) {
                    onClosePopover()
                    state.openManualInput()
                }
            }
            .padding(8)

            Divider().opacity(0.3)

            // Quick Prompt Preset Bar
            VStack(alignment: .leading, spacing: 5) {
                Text("当前场景 Prompt")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 4)

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 5), GridItem(.flexible(), spacing: 5)], spacing: 5) {
                    ForEach(state.config.prompts.prefix(4)) { preset in
                        let sel = state.config.activePromptId == preset.id
                        Button {
                            state.selectPrompt(preset.id)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: preset.icon)
                                    .font(.system(size: 10, weight: .semibold))
                                Text(preset.name)
                                    .font(.system(size: 11, weight: sel ? .bold : .medium))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(sel ? SnapTheme.accentBlue : .primary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5.5)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(sel ? SnapTheme.accentBlue.opacity(0.16) : SnapTheme.recessed(scheme))
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)

            Divider().opacity(0.3)

            // Footer
            HStack(spacing: 6) {
                Button {
                    onClosePopover()
                    onOpenSettings()
                } label: {
                    Label("引擎与设置", systemImage: "gearshape")
                        .font(.system(size: 11.5, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(SnapTheme.recessed(scheme), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(TactileScaleButtonStyle(scale: 0.95))

                Button {
                    onQuit()
                } label: {
                    Label("退出", systemImage: "power")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(SnapTheme.accentRed)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(SnapTheme.accentRed.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(TactileScaleButtonStyle(scale: 0.95))
            }
            .padding(9)
        }
        .frame(width: 276)
    }

    private func actionRow(icon: String, tint: Color, title: String, shortcut: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 24, height: 24)
                    .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.primary)
                Spacer()
                if !shortcut.isEmpty {
                    Text(shortcut)
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 2)
                        .background(SnapTheme.pill(scheme), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
