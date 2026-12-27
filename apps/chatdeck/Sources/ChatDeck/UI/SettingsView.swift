import AppKit
import SwiftUI

@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    init(store: SettingsStore, orchestrator: WindowOrchestrator, onOpenAppPicker: @escaping () -> Void) {
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 540, height: 560),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        super.init(window: win)

        win.delegate = self
        win.title = "ChatDeck 偏好设置"
        win.isReleasedWhenClosed = false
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
        WindowOrchestrator.shared.isAuxiliaryWindowOpen = true
        window?.center()
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        WindowOrchestrator.shared.isAuxiliaryWindowOpen = false
    }
}

struct SettingsView: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var orchestrator: WindowOrchestrator
    let onOpenAppPicker: () -> Void

    var body: some View {
        Form {
            // Accessibility Permission Section
            Section("系统权限") {
                HStack(spacing: 12) {
                    Image(systemName: orchestrator.hasAccessibilityPermission ? "checkmark.shield.fill" : "exclamationmark.triangle.fill")
                        .font(.title2)
                        .foregroundColor(orchestrator.hasAccessibilityPermission ? .green : .orange)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(orchestrator.hasAccessibilityPermission ? "辅助功能权限已开启" : "尚未开启辅助功能权限")
                            .font(.body.weight(.medium))
                        Text("用于调整各聊天软件的窗口位置、大小以及读取程序坞未读红点。")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }

                    Spacer()

                    if !orchestrator.hasAccessibilityPermission {
                        Button("前往开启") {
                            AccessibilityHelper.openAccessibilitySettings()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
                .padding(.vertical, 4)
            }

            // Behavior Section
            Section("窗口与行为") {
                Toggle("移动或缩放窗口时自动隐藏其他已整合应用", isOn: $store.settings.hideInactiveManagedApps)
                Toggle("点击未启动的应用时自动启动", isOn: $store.settings.autoLaunchOnSelect)
                Toggle("汇总未读消息角标到 ChatDeck 程序坞图标", isOn: $store.settings.syncCombinedDockBadge)
                Toggle("在顶部菜单栏显示快捷图标", isOn: $store.settings.showMenuBarIcon)

                HStack {
                    Text("左侧栏宽度")
                    Spacer()
                    Slider(value: $store.settings.sidebarWidth, in: 64...84, step: 2)
                        .frame(width: 180)
                    Text("\(Int(store.settings.sidebarWidth)) px")
                        .monospacedDigit()
                        .foregroundColor(.secondary)
                        .frame(width: 44, alignment: .trailing)
                }

                HStack {
                    Text("窗口位置异常或外接屏断开后找不到窗口？")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Spacer()
                    Button("居中重置窗口") {
                        orchestrator.resetWindowToCenter()
                    }
                }
            }

            // Shortcuts Section
            Section("快捷键") {
                Picker("全局呼出 / 隐藏工作台", selection: $store.settings.globalToggleShortcut) {
                    ForEach(GlobalToggleShortcut.allCases) { option in
                        Text(option.displayName).tag(option)
                    }
                }

                Picker("数字键快速切换应用", selection: $store.settings.switchModifier) {
                    ForEach(SwitchShortcutModifier.allCases) { option in
                        Text(option.displayName).tag(option)
                    }
                }

                if store.settings.switchModifier != .disabled {
                    Toggle("数字键切换在任意软件中全局生效（默认仅在聊天窗口激活时生效）", isOn: $store.settings.switchShortcutGlobal)
                }
            }

            // Managed Apps Section
            Section {
                if store.apps.isEmpty {
                    Text("列表为空，请点击下方「添加应用」。")
                        .foregroundColor(.secondary)
                } else {
                    ForEach(Array(store.apps.enumerated()), id: \.element.id) { idx, app in
                        HStack(spacing: 10) {
                            Text("\(idx + 1)")
                                .font(.caption.monospacedDigit())
                                .foregroundColor(.secondary)
                                .frame(width: 18)

                            Image(nsImage: app.loadIcon())
                                .resizable()
                                .frame(width: 24, height: 24)

                            VStack(alignment: .leading, spacing: 1) {
                                Text(app.displayName)
                                    .font(.body)
                                Text(app.bundleIdentifier)
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }

                            Spacer()

                            Button {
                                store.moveApp(id: app.id, toIndex: idx - 1)
                            } label: {
                                Image(systemName: "chevron.up")
                            }
                            .buttonStyle(.borderless)
                            .disabled(idx == 0)

                            Button {
                                store.moveApp(id: app.id, toIndex: idx + 1)
                            } label: {
                                Image(systemName: "chevron.down")
                            }
                            .buttonStyle(.borderless)
                            .disabled(idx == store.apps.count - 1)

                            Button {
                                store.removeApp(app)
                            } label: {
                                Image(systemName: "trash")
                                    .foregroundColor(.red)
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }

                HStack {
                    Button("添加更多应用…") {
                        onOpenAppPicker()
                    }
                    Spacer()
                    Button("恢复默认 4 个聊天软件") {
                        store.resetDefaults()
                    }
                }
            } header: {
                Text("已整合的应用（可在侧边栏直接拖拽排序）")
            }

            // Software Update Section
            Section("版本与更新") {
                ChatDeckUpdateRow(updater: ChatDeckAppDelegate.updater)
            }
        }
        .formStyle(.grouped)
        .frame(width: 540, height: 610)
    }
}

private struct ChatDeckUpdateRow: View {
    @ObservedObject var updater: MacToolsUpdater

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text("ChatDeck \(updater.currentDisplayVersion)")
                        .font(.body.weight(.medium))
                        .monospacedDigit()
                    if let rel = updater.status.availableRelease {
                        Text("可更新至 \(rel.displayVersion)")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Color(red: 0.188, green: 0.820, blue: 0.345))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color(red: 0.188, green: 0.820, blue: 0.345).opacity(0.14), in: Capsule())
                    }
                }
                Text("每 24 小时自动检查 GitHub Releases，支持应用内 SHA-256 校验与一键替换重启。")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Spacer()

            if updater.status.availableRelease != nil {
                Button("一键下载更新") {
                    updater.presentUpdateWindow()
                }
                .buttonStyle(.borderedProminent)
                .tint(Color(red: 0.157, green: 0.718, blue: 0.318))
            } else {
                Button(updater.status == .checking ? "检查中…" : "检查更新") {
                    updater.checkForUpdates(manual: true, openWindow: true)
                }
                .disabled(updater.status.isBusy)
            }
        }
        .padding(.vertical, 2)
    }
}
