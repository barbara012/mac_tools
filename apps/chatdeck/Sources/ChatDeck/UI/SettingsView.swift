import AppKit
import SwiftUI

@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    init(store: SettingsStore, orchestrator: WindowOrchestrator, onOpenAppPicker: @escaping () -> Void) {
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 650),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        super.init(window: win)

        win.delegate = self
        win.title = "ChatDeck 偏好设置"
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.isMovableByWindowBackground = true
        win.isReleasedWhenClosed = false
        win.isRestorable = false
        win.backgroundColor = ChatDeckTheme.canvasNSColor
        win.center()

        let root = SettingsView(
            store: store,
            orchestrator: orchestrator,
            onOpenAppPicker: onOpenAppPicker
        )
        win.contentView = NSHostingView(rootView: root)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func present() {
        window?.center()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

struct SettingsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var store: SettingsStore
    @ObservedObject var orchestrator: WindowOrchestrator
    let onOpenAppPicker: () -> Void

    @State private var showResetDefaultsAlert = false

    var body: some View {
        ZStack {
            ChatDeckTheme.canvas(colorScheme)
                .ignoresSafeArea()

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 12) {
                    headerBanner
                    behaviorCard
                    shortcutsCard
                    managedAppsCard
                    updateCard
                }
                .padding(.horizontal, 18)
                .padding(.top, 36)
                .padding(.bottom, 20)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .frame(width: 560, height: 650)
    }

    // MARK: - Brand Header Banner

    private var headerBanner: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(ChatDeckTheme.greenText(colorScheme).opacity(colorScheme == .dark ? 0.16 : 0.11))
                    .frame(width: 44, height: 44)
                Image(systemName: "rectangle.split.2x1.fill")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundColor(ChatDeckTheme.greenText(colorScheme))
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text("ChatDeck")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(ChatDeckTheme.textPrimary(colorScheme))

                    HStack(spacing: 4) {
                        Circle()
                            .fill(orchestrator.hasAccessibilityPermission
                                ? ChatDeckTheme.greenText(colorScheme)
                                : ChatDeckTheme.amberText(colorScheme))
                            .frame(width: 6, height: 6)
                        Text(orchestrator.hasAccessibilityPermission ? "已授权 · \(store.apps.count) 个应用" : "待开启辅助功能")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(orchestrator.hasAccessibilityPermission
                                ? ChatDeckTheme.greenText(colorScheme)
                                : ChatDeckTheme.amberText(colorScheme))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        Capsule().fill(
                            (orchestrator.hasAccessibilityPermission
                                ? ChatDeckTheme.greenText(colorScheme)
                                : ChatDeckTheme.amberText(colorScheme))
                                .opacity(colorScheme == .dark ? 0.16 : 0.11)
                        )
                    )
                }

                Text("原生 macOS 聊天窗口聚合工作台 · 120Hz 窗口同步与未读角标汇总")
                    .font(.system(size: 12))
                    .foregroundColor(ChatDeckTheme.textSecondary(colorScheme))
            }

            Spacer(minLength: 0)

            if !orchestrator.hasAccessibilityPermission {
                Button {
                    AccessibilityHelper.openAccessibilitySettings()
                } label: {
                    Text("前往授权")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(ChatDeckTheme.ctaGreenFill))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 4)
        .padding(.bottom, 2)
    }

    // MARK: - Window & Behavior Card

    private var behaviorCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionTitle("窗口与行为")

            settingsToggleRow(
                title: "移动或缩放窗口时自动隐藏其他应用",
                subtitle: "拖动工作台时保持背景整洁，不露出重叠窗口",
                isOn: $store.settings.hideInactiveManagedApps
            )
            rowDivider
            settingsToggleRow(
                title: "点击未启动的应用时自动启动",
                subtitle: "切换至未运行的聊天软件时自动拉起并吸附",
                isOn: $store.settings.autoLaunchOnSelect
            )
            rowDivider
            settingsToggleRow(
                title: "汇总未读角标到 ChatDeck 程序坞图标",
                subtitle: "通过 LaunchServices 零开销实时读取各应用未读数",
                isOn: $store.settings.syncCombinedDockBadge
            )
            rowDivider
            settingsToggleRow(
                title: "在顶部菜单栏显示快捷图标",
                subtitle: nil,
                isOn: $store.settings.showMenuBarIcon
            )
            rowDivider

            HStack(spacing: 12) {
                Text("左侧栏宽度")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(ChatDeckTheme.textPrimary(colorScheme))
                Spacer()
                Slider(value: $store.settings.sidebarWidth, in: 64...84, step: 2)
                    .tint(ChatDeckTheme.ctaGreenFill)
                    .frame(width: 170)
                Text("\(Int(store.settings.sidebarWidth)) px")
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundColor(ChatDeckTheme.textSecondary(colorScheme))
                    .frame(width: 42, alignment: .trailing)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)

            rowDivider

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("窗口位置重置")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(ChatDeckTheme.textPrimary(colorScheme))
                    Text("外接显示器断开后找不到窗口时，可一键拉回当前主屏居中")
                        .font(.system(size: 11.5))
                        .foregroundColor(ChatDeckTheme.textSecondary(colorScheme))
                }
                Spacer()
                Button {
                    orchestrator.resetWindowToCenter()
                } label: {
                    Text("居中重置")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(ChatDeckTheme.textPrimary(colorScheme))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(ChatDeckTheme.recessed(colorScheme)))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
        }
        .chatDeckCard()
    }

    // MARK: - Shortcuts Card

    private var shortcutsCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionTitle("快捷键")

            HStack(spacing: 12) {
                Text("全局呼出 / 隐藏工作台")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(ChatDeckTheme.textPrimary(colorScheme))
                Spacer()
                Picker("", selection: $store.settings.globalToggleShortcut) {
                    ForEach(GlobalToggleShortcut.allCases) { option in
                        Text(option.displayName).tag(option)
                    }
                }
                .labelsHidden()
                .frame(width: 196)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)

            rowDivider

            HStack(spacing: 12) {
                Text("数字键快速切换应用")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(ChatDeckTheme.textPrimary(colorScheme))
                Spacer()
                Picker("", selection: $store.settings.switchModifier) {
                    ForEach(SwitchShortcutModifier.allCases) { option in
                        Text(option.displayName).tag(option)
                    }
                }
                .labelsHidden()
                .frame(width: 196)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)

            if store.settings.switchModifier != .disabled {
                rowDivider
                settingsToggleRow(
                    title: "数字键切换在任意软件中全局生效",
                    subtitle: "关闭时仅在 ChatDeck 或已整合聊天窗口前台生效",
                    isOn: $store.settings.switchShortcutGlobal
                )
            }
        }
        .chatDeckCard()
    }

    // MARK: - Managed Apps Card

    private var managedAppsCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                sectionTitle("已整合的应用（侧边栏支持拖拽排序）")
                Spacer()
                Button {
                    onOpenAppPicker()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                            .font(.system(size: 10.5, weight: .bold))
                        Text("添加应用")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(ChatDeckTheme.ctaGreenFill))
                }
                .buttonStyle(.plain)
                .padding(.trailing, 14)
                .padding(.top, 10)
            }

            if store.apps.isEmpty {
                Text("列表为空，请点击右上角「添加应用」。")
                    .font(.system(size: 12.5))
                    .foregroundColor(ChatDeckTheme.textSecondary(colorScheme))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
            } else {
                ForEach(Array(store.apps.enumerated()), id: \.element.id) { idx, app in
                    if idx > 0 {
                        rowDivider
                    }
                    HStack(spacing: 10) {
                        Text("\(idx + 1)")
                            .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                            .foregroundColor(ChatDeckTheme.textTertiary(colorScheme))
                            .frame(width: 16, alignment: .center)

                        Image(nsImage: app.loadIcon())
                            .resizable()
                            .interpolation(.high)
                            .frame(width: 26, height: 26)

                        VStack(alignment: .leading, spacing: 1) {
                            Text(app.displayName)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundColor(ChatDeckTheme.textPrimary(colorScheme))
                            Text(app.bundleIdentifier)
                                .font(.system(size: 11))
                                .foregroundColor(ChatDeckTheme.textTertiary(colorScheme))
                                .lineLimit(1)
                        }

                        Spacer()

                        HStack(spacing: 4) {
                            SettingsRowIconButton(systemName: "chevron.up", disabled: idx == 0) {
                                store.moveApp(id: app.id, toIndex: idx - 1)
                            }
                            SettingsRowIconButton(systemName: "chevron.down", disabled: idx == store.apps.count - 1) {
                                store.moveApp(id: app.id, toIndex: idx + 1)
                            }
                            SettingsRowIconButton(
                                systemName: "trash",
                                tint: ChatDeckTheme.redText(colorScheme),
                                disabled: false
                            ) {
                                store.removeApp(app)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                }
            }

            rowDivider

            HStack {
                Text("共 \(store.apps.count) 个应用")
                    .font(.system(size: 11.5))
                    .foregroundColor(ChatDeckTheme.textTertiary(colorScheme))
                Spacer()
                Button {
                    showResetDefaultsAlert = true
                } label: {
                    Text("恢复默认 4 个聊天软件")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(ChatDeckTheme.textSecondary(colorScheme))
                }
                .buttonStyle(.plain)
                .alert("恢复默认应用列表？", isPresented: $showResetDefaultsAlert) {
                    Button("取消", role: .cancel) {}
                    Button("恢复默认", role: .destructive) {
                        store.resetDefaults()
                    }
                } message: {
                    Text("将重置为默认的 4 个聊天应用（Telegram、QQ、微信、企业微信），你手动添加的其他应用和排序将被清除。")
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
        }
        .chatDeckCard()
    }

    // MARK: - Software Update Card

    private var updateCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionTitle("版本与更新")
            ChatDeckUpdateRow(updater: ChatDeckAppDelegate.updater)
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
                .padding(.top, 2)
        }
        .chatDeckCard()
    }

    // MARK: - Reusable Row Helpers

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundColor(ChatDeckTheme.textSecondary(colorScheme))
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 6)
    }

    private var rowDivider: some View {
        Rectangle()
            .fill(ChatDeckTheme.separator(colorScheme))
            .frame(height: 0.5)
            .padding(.leading, 16)
    }

    private func settingsToggleRow(title: String, subtitle: String?, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(ChatDeckTheme.textPrimary(colorScheme))
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundColor(ChatDeckTheme.textSecondary(colorScheme))
                }
            }
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(ChatDeckTheme.ctaGreenFill)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}

private struct SettingsRowIconButton: View {
    @Environment(\.colorScheme) private var colorScheme
    let systemName: String
    var tint: Color? = nil
    let disabled: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundColor(
                    disabled
                        ? ChatDeckTheme.textTertiary(colorScheme).opacity(0.45)
                        : (tint ?? (isHovered ? ChatDeckTheme.textPrimary(colorScheme) : ChatDeckTheme.textSecondary(colorScheme)))
                )
                .frame(width: 24, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(!disabled && isHovered ? ChatDeckTheme.hoverFill(colorScheme) : .clear)
                )
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .onHover { hovering in
            isHovered = hovering
        }
    }
}

private struct ChatDeckUpdateRow: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var updater: MacToolsUpdater

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text("ChatDeck \(updater.currentDisplayVersion)")
                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                        .foregroundColor(ChatDeckTheme.textPrimary(colorScheme))
                    if let rel = updater.status.availableRelease {
                        Text("可更新至 \(rel.displayVersion)")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(ChatDeckTheme.greenText(colorScheme))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(
                                Capsule().fill(ChatDeckTheme.greenText(colorScheme).opacity(colorScheme == .dark ? 0.16 : 0.11))
                            )
                    }
                }
                Text("每 24 小时自动检查 GitHub Releases，支持 SHA-256 校验与一键替换重启。")
                    .font(.system(size: 11.5))
                    .foregroundColor(ChatDeckTheme.textSecondary(colorScheme))
            }

            Spacer()

            if updater.status.availableRelease != nil {
                Button {
                    updater.presentUpdateWindow()
                } label: {
                    Text("一键下载更新")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(ChatDeckTheme.ctaGreenFill))
                }
                .buttonStyle(.plain)
            } else {
                Button {
                    updater.checkForUpdates(manual: true, openWindow: true)
                } label: {
                    Text(updater.status == .checking ? "检查中…" : "检查更新")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(ChatDeckTheme.textPrimary(colorScheme))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(ChatDeckTheme.recessed(colorScheme)))
                }
                .buttonStyle(.plain)
                .disabled(updater.status.isBusy)
            }
        }
    }
}
