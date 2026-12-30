import AppKit
import SwiftUI

struct StageView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var orchestrator: WindowOrchestrator
    let onOpenAppPicker: () -> Void

    var body: some View {
        ZStack {
            ChatDeckTheme.canvas(colorScheme)
                .ignoresSafeArea()

            switch orchestrator.stageState {
            case .hidden:
                EmptyView()

            case .needsAccessibility:
                permissionCard

            case .noAppsConfigured:
                emptyAppsCard

            case .notInstalled(let app):
                appStatusCard(
                    app: app,
                    title: "未检测到 \(app.displayName)",
                    subtitle: "请确认该应用已安装在「应用程序」目录，或点击左侧 + 重新添加。",
                    buttonTitle: "添加其他应用",
                    isLoading: false
                ) {
                    onOpenAppPicker()
                }

            case .notRunning(let app):
                appStatusCard(
                    app: app,
                    title: "\(app.displayName) 尚未启动",
                    subtitle: "启动后主窗口将自动吸附到此工作台。",
                    buttonTitle: "立即启动 \(app.displayName)",
                    isLoading: false
                ) {
                    orchestrator.launchApp(app)
                }

            case .launching(let app):
                appStatusCard(
                    app: app,
                    title: "正在打开 \(app.displayName)…",
                    subtitle: "检测到主窗口后会自动对齐位置与大小",
                    buttonTitle: nil,
                    isLoading: true
                ) {}

            case .noWindow(let app):
                appStatusCard(
                    app: app,
                    title: "\(app.displayName) 主窗口已关闭",
                    subtitle: "应用仍在后台运行，点击下方按钮可立刻恢复主窗口。",
                    buttonTitle: "重新打开窗口",
                    isLoading: false
                ) {
                    orchestrator.reopenAppWindow(app)
                }

            case .detached(let app):
                appStatusCard(
                    app: app,
                    title: "\(app.displayName) 为独立窗口模式",
                    subtitle: "该应用当前不自动吸附，你可以随时恢复整合。",
                    buttonTitle: "恢复窗口整合",
                    isLoading: false
                ) {
                    orchestrator.toggleDetachApp(app)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var permissionCard: some View {
        VStack(spacing: 18) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(ChatDeckTheme.greenText(colorScheme).opacity(colorScheme == .dark ? 0.16 : 0.11))
                    .frame(width: 60, height: 60)
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundColor(ChatDeckTheme.greenText(colorScheme))
            }

            VStack(spacing: 6) {
                Text("需要开启「辅助功能」权限")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(ChatDeckTheme.textPrimary(colorScheme))

                Text("ChatDeck 通过 macOS 原生辅助功能接口统一管理聊天窗口位置、大小和未读角标，不会注入进程或读取聊天内容。")
                    .font(.system(size: 13))
                    .foregroundColor(ChatDeckTheme.textSecondary(colorScheme))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 380)
            }

            VStack(alignment: .leading, spacing: 8) {
                permissionStepRow("1", "点击下方按钮打开「系统设置 → 隐私与安全性 → 辅助功能」")
                permissionStepRow("2", "在列表中勾选并开启 ChatDeck")
                permissionStepRow("3", "开启后此处自动生效，无需手动重启")
            }
            .padding(14)
            .frame(maxWidth: 380, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(ChatDeckTheme.recessed(colorScheme))
            )

            HStack(spacing: 10) {
                Button {
                    AccessibilityHelper.openAccessibilitySettings()
                } label: {
                    Text("打开辅助功能设置")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 9)
                        .background(Capsule().fill(ChatDeckTheme.ctaGreenFill))
                }
                .buttonStyle(.plain)

                Button {
                    AccessibilityHelper.requestPermissionPrompt()
                } label: {
                    Text("弹出系统提示")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(ChatDeckTheme.textPrimary(colorScheme))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(Capsule().fill(ChatDeckTheme.recessed(colorScheme)))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(32)
        .chatDeckCard(cornerRadius: 18)
        .padding(24)
    }

    private func permissionStepRow(_ step: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(step)
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundColor(ChatDeckTheme.greenText(colorScheme))
                .frame(width: 18, height: 18)
                .background(
                    Circle().fill(ChatDeckTheme.greenText(colorScheme).opacity(colorScheme == .dark ? 0.16 : 0.12))
                )
            Text(text)
                .font(.system(size: 12.5))
                .foregroundColor(ChatDeckTheme.textSecondary(colorScheme))
        }
    }

    private var emptyAppsCard: some View {
        VStack(spacing: 16) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(ChatDeckTheme.recessed(colorScheme))
                    .frame(width: 60, height: 60)
                Image(systemName: "square.stack.3d.up.fill")
                    .font(.system(size: 26))
                    .foregroundColor(ChatDeckTheme.textSecondary(colorScheme))
            }

            VStack(spacing: 6) {
                Text("还没有添加任何应用")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(ChatDeckTheme.textPrimary(colorScheme))

                Text("把 Telegram、QQ、微信、企业微信或任意 macOS 应用加入工作台。")
                    .font(.system(size: 13))
                    .foregroundColor(ChatDeckTheme.textSecondary(colorScheme))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 320)
            }

            Button {
                onOpenAppPicker()
            } label: {
                Text("添加应用")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 9)
                    .background(Capsule().fill(ChatDeckTheme.ctaGreenFill))
            }
            .buttonStyle(.plain)
            .padding(.top, 2)
        }
        .padding(32)
        .chatDeckCard(cornerRadius: 18)
        .padding(24)
    }

    private func appStatusCard(
        app: ManagedApp,
        title: String,
        subtitle: String,
        buttonTitle: String?,
        isLoading: Bool,
        action: @escaping () -> Void
    ) -> some View {
        VStack(spacing: 16) {
            Image(nsImage: app.loadIcon())
                .resizable()
                .interpolation(.high)
                .frame(width: 64, height: 64)
                .shadow(color: .black.opacity(colorScheme == .dark ? 0.35 : 0.12), radius: 8, y: 4)

            VStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(ChatDeckTheme.textPrimary(colorScheme))

                Text(subtitle)
                    .font(.system(size: 13))
                    .foregroundColor(ChatDeckTheme.textSecondary(colorScheme))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 340)
            }

            if isLoading {
                ProgressView()
                    .controlSize(.small)
                    .padding(.top, 4)
            } else if let buttonTitle {
                Button(action: action) {
                    Text(buttonTitle)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 9)
                        .background(Capsule().fill(ChatDeckTheme.ctaGreenFill))
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
            }
        }
        .padding(32)
        .chatDeckCard(cornerRadius: 18)
        .padding(24)
    }
}
