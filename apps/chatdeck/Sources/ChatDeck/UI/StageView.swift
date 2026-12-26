import AppKit
import SwiftUI

struct StageView: View {
    @ObservedObject var orchestrator: WindowOrchestrator
    let onOpenAppPicker: () -> Void

    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor).opacity(0.45)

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
                    subtitle: "点击下方按钮启动后，窗口将自动吸附到此工作台。",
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
                    subtitle: "应用仍在后台运行，你可以重新打开它的主窗口。",
                    buttonTitle: "重新打开窗口",
                    isLoading: false
                ) {
                    orchestrator.reopenAppWindow(app)
                }

            case .detached(let app):
                appStatusCard(
                    app: app,
                    title: "\(app.displayName) 当前为独立窗口模式",
                    subtitle: "该应用已暂时取消自动吸附，你可以随时恢复整合。",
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
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 46))
                .foregroundStyle(.blue.gradient)

            Text("需要开启「辅助功能」权限")
                .font(.title2.weight(.semibold))

            Text("ChatDeck 通过 macOS 原生辅助功能接口统一管理聊天软件的窗口位置、大小和未读红点，不会注入进程或读取任何聊天内容。")
                .font(.body)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)

            VStack(alignment: .leading, spacing: 8) {
                Label("1. 点击下方按钮打开「系统设置 → 隐私与安全性 → 辅助功能」", systemImage: "1.circle.fill")
                Label("2. 在列表中勾选并开启 ChatDeck", systemImage: "2.circle.fill")
                Label("3. 开启后此处会自动生效，无需手动重启", systemImage: "3.circle.fill")
            }
            .font(.callout)
            .foregroundColor(.secondary)
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.primary.opacity(0.05))
            )

            HStack(spacing: 12) {
                Button("打开辅助功能设置") {
                    AccessibilityHelper.openAccessibilitySettings()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                Button("弹出系统授权提示") {
                    AccessibilityHelper.requestPermissionPrompt()
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }
        }
        .padding(32)
    }

    private var emptyAppsCard: some View {
        VStack(spacing: 16) {
            Image(systemName: "square.stack.3d.up.fill")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
            Text("还没有添加任何应用")
                .font(.title3.weight(.semibold))
            Text("点击下方按钮把 Telegram、QQ、微信、企业微信或其他任意 macOS 应用加入工作台。")
                .font(.body)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)
            Button("添加应用") {
                onOpenAppPicker()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .padding(32)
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
                .frame(width: 72, height: 72)
                .shadow(color: .black.opacity(0.14), radius: 8, y: 4)

            Text(title)
                .font(.title3.weight(.semibold))

            Text(subtitle)
                .font(.body)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)

            if isLoading {
                ProgressView()
                    .controlSize(.regular)
                    .padding(.top, 4)
            } else if let buttonTitle {
                Button(buttonTitle, action: action)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .padding(.top, 4)
            }
        }
        .padding(32)
    }
}
