import AppKit
import RimeStudioCore
import SwiftUI

struct MainWindowView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var state: RimeStudioState
    @ObservedObject var updater: MacToolsUpdater
    @ObservedObject var squirrelInstaller: SquirrelInstaller

    var body: some View {
        ZStack(alignment: .bottom) {
            HStack(spacing: 0) {
                sidebarColumn
                    .frame(width: 214)

                Rectangle()
                    .fill(RimeTheme.hairline(colorScheme))
                    .frame(width: 0.5)

                VStack(spacing: 0) {
                    if !state.installation.isSquirrelInstalled || !squirrelInstaller.isInputSourceEnabled {
                        squirrelReadinessBanner
                    }

                    detailContent
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                    bottomActionBar
                }
                .background(RimeTheme.canvas(colorScheme))
            }
            .ignoresSafeArea()

            // Floating toast feedback banner
            if let toast = state.toast {
                HStack(spacing: 8) {
                    Image(systemName: toast.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(toast.isError ? RimeTheme.redText(colorScheme) : RimeTheme.greenText(colorScheme))
                    Text(toast.message)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(RimeTheme.textPrimary(colorScheme))
                        .lineLimit(2)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(
                    Capsule(style: .continuous)
                        .fill(RimeTheme.card(colorScheme))
                        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.45 : 0.14), radius: 12, y: 4)
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(
                            (toast.isError ? RimeTheme.redText(colorScheme) : RimeTheme.greenText(colorScheme)).opacity(0.35),
                            lineWidth: 0.75
                        )
                )
                .padding(.bottom, 72)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.28, dampingFraction: 0.82), value: state.toast)
        .frame(minWidth: 920, minHeight: 640)
        .sheet(isPresented: $squirrelInstaller.isPresentingSheet) {
            SquirrelSetupSheet(state: state, installer: squirrelInstaller)
        }
    }

    // MARK: - Contextual Onboarding / Activation Banner (Hidden once Squirrel is installed & enabled)

    private var squirrelReadinessBanner: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: state.installation.isSquirrelInstalled
                    ? "keyboard.badge.ellipsis"
                    : "square.and.arrow.down.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(RimeTheme.amberText(colorScheme))
                    .frame(width: 28, height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(RimeTheme.amberText(colorScheme).opacity(colorScheme == .dark ? 0.18 : 0.13))
                    )

                VStack(alignment: .leading, spacing: 1.5) {
                    if !state.installation.isSquirrelInstalled {
                        let verText = squirrelInstaller.latestRelease.map { "官方最新版 \($0.displayVersion)" } ?? "官方签名安装包"
                        Text("尚未安装鼠须管（Squirrel）输入法")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundColor(RimeTheme.textPrimary(colorScheme))
                        Text("无需命令行或 Homebrew，支持应用内一键下载并校验安装 \(verText)")
                            .font(.system(size: 11))
                            .foregroundColor(RimeTheme.textSecondary(colorScheme))
                    } else {
                        Text("鼠须管已安装，但尚未在系统输入法列表中启用")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundColor(RimeTheme.textPrimary(colorScheme))
                        Text("启用后即可在菜单栏切换到「鼠须管」打字；如刚安装未出现，请注销重登 macOS")
                            .font(.system(size: 11))
                            .foregroundColor(RimeTheme.textSecondary(colorScheme))
                    }
                }

                Spacer()

                if !state.installation.isSquirrelInstalled {
                    Button {
                        squirrelInstaller.openSheetAndCheck(
                            isInstalled: false,
                            localVersion: ""
                        )
                    } label: {
                        Label("一键安装鼠须管", systemImage: "arrow.down.circle.fill")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(RimeTheme.ctaGreenFill))
                    }
                    .buttonStyle(.plain)
                } else {
                    Button {
                        if squirrelInstaller.tryEnableSquirrelInputSource() {
                            state.showToast("已成功启用鼠须管输入法！")
                        } else {
                            squirrelInstaller.openKeyboardInputSourcesSettings()
                        }
                    } label: {
                        Text("一键启用")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 5.5)
                            .background(Capsule().fill(RimeTheme.ctaGreenFill))
                    }
                    .buttonStyle(.plain)

                    Button {
                        squirrelInstaller.openKeyboardInputSourcesSettings()
                    } label: {
                        Text("键盘设置")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundColor(RimeTheme.textPrimary(colorScheme))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5.5)
                            .background(Capsule().fill(RimeTheme.recessed(colorScheme)))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 34)
            .padding(.bottom, 10)
            .background(RimeTheme.card(colorScheme))

            Rectangle()
                .fill(RimeTheme.hairline(colorScheme))
                .frame(height: 0.5)
        }
    }

    // MARK: - Left Sidebar

    private var sidebarColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Brand header below macOS traffic lights
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(RimeTheme.greenText(colorScheme).opacity(colorScheme == .dark ? 0.18 : 0.12))
                            .frame(width: 34, height: 34)
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(RimeTheme.greenText(colorScheme))
                    }

                    VStack(alignment: .leading, spacing: 1) {
                        Text("RimeStudio")
                            .font(.system(size: 14.5, weight: .bold))
                            .foregroundColor(RimeTheme.textPrimary(colorScheme))
                        Text("鼠须管配置台")
                            .font(.system(size: 11))
                            .foregroundColor(RimeTheme.textSecondary(colorScheme))
                    }
                }

                // Interactive Squirrel environment status pill (click to install / update Squirrel)
                Button {
                    squirrelInstaller.openSheetAndCheck(
                        isInstalled: state.installation.isSquirrelInstalled,
                        localVersion: state.installation.distributionVersion
                    )
                } label: {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(state.installation.isSquirrelInstalled
                                ? RimeTheme.greenText(colorScheme)
                                : RimeTheme.amberText(colorScheme))
                            .frame(width: 6.5, height: 6.5)

                        if state.installation.isSquirrelInstalled {
                            let ver = state.installation.distributionVersion.isEmpty ? "已安装" : "Squirrel \(state.installation.distributionVersion)"
                            Text(squirrelInstaller.status.hasActionableUpdate ? "鼠须管有新版" : ver)
                                .font(.system(size: 11, weight: .medium).monospacedDigit())
                                .foregroundColor(squirrelInstaller.status.hasActionableUpdate
                                    ? RimeTheme.greenText(colorScheme)
                                    : RimeTheme.textSecondary(colorScheme))
                                .lineLimit(1)
                        } else {
                            Text("未安装 · 点击安装")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(RimeTheme.amberText(colorScheme))
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: state.installation.isSquirrelInstalled ? "arrow.down.circle" : "plus.circle.fill")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundColor(state.installation.isSquirrelInstalled
                                ? (squirrelInstaller.status.hasActionableUpdate
                                    ? RimeTheme.greenText(colorScheme)
                                    : RimeTheme.textTertiary(colorScheme))
                                : RimeTheme.amberText(colorScheme))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6.5)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(RimeTheme.recessed(colorScheme))
                    )
                }
                .buttonStyle(.plain)
                .help("点击安装、更新或检测鼠须管输入法本体")
            }
            .padding(.horizontal, 14)
            .padding(.top, 42)
            .padding(.bottom, 14)

            // Navigation tabs
            VStack(spacing: 3) {
                ForEach(RimeNavTab.allCases) { tab in
                    SidebarNavRow(
                        tab: tab,
                        isSelected: state.selectedTab == tab,
                        badgeText: navBadge(for: tab)
                    ) {
                        state.selectedTab = tab
                    }
                }
            }
            .padding(.horizontal, 10)

            Spacer(minLength: 12)

            // Footer utility & updater
            VStack(spacing: 6) {
                Button {
                    state.openUserRimeFolder()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "folder")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(RimeTheme.textSecondary(colorScheme))
                            .frame(width: 16)
                        Text("打开配置目录")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(RimeTheme.textSecondary(colorScheme))
                        Spacer()
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(RimeTheme.textTertiary(colorScheme))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(RimeTheme.recessed(colorScheme))
                    )
                }
                .buttonStyle(.plain)

                Button {
                    if updater.status.availableRelease != nil {
                        updater.presentUpdateWindow()
                    } else {
                        updater.checkForUpdates(manual: true, openWindow: true)
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.down.circle")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(updater.status.availableRelease != nil
                                ? RimeTheme.greenText(colorScheme)
                                : RimeTheme.textSecondary(colorScheme))
                            .frame(width: 16)
                        Text(updater.status.availableRelease != nil ? "有新版本可更新" : "RimeStudio \(updater.currentDisplayVersion)")
                            .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                            .foregroundColor(updater.status.availableRelease != nil
                                ? RimeTheme.greenText(colorScheme)
                                : RimeTheme.textSecondary(colorScheme))
                            .lineLimit(1)
                        Spacer()
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 14)
        }
        .background(RimeTheme.sidebar(colorScheme))
    }

    private func navBadge(for tab: RimeNavTab) -> String? {
        switch tab {
        case .schemas:
            let count = state.defaultCustom.enabledSchemas.count
            return count > 0 ? "\(count)" : nil
        case .appOptions:
            let count = state.squirrelCustom.appOptions.count
            return count > 0 ? "\(count)" : nil
        case .syncBackup:
            let count = state.backups.count
            return count > 0 ? "\(count)" : nil
        default:
            return nil
        }
    }

    // MARK: - Detail View Router

    @ViewBuilder
    private var detailContent: some View {
        switch state.selectedTab {
        case .appearance:
            AppearanceView(state: state)
        case .schemas:
            SchemasView(state: state)
        case .inputKeys:
            InputKeysView(state: state)
        case .appOptions:
            AppOptionsView(state: state)
        case .syncBackup:
            SyncBackupView(state: state, squirrelInstaller: squirrelInstaller)
        case .yamlInspector:
            YAMLInspectorView(state: state)
        }
    }

    // MARK: - Sticky Bottom Action Bar

    private var bottomActionBar: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(RimeTheme.hairline(colorScheme))
                .frame(height: 0.5)

            HStack(spacing: 12) {
                HStack(spacing: 7) {
                    Circle()
                        .fill(state.hasUnsavedChanges
                            ? RimeTheme.amberText(colorScheme)
                            : RimeTheme.greenText(colorScheme))
                        .frame(width: 7, height: 7)
                    Text(state.hasUnsavedChanges
                        ? "有未部署的配置改动（写入前会自动备份旧配置）"
                        : "当前配置与磁盘同步 · 快捷键 ⌘S 可随时保存并部署")
                        .font(.system(size: 12))
                        .foregroundColor(RimeTheme.textSecondary(colorScheme))
                }

                Spacer()

                if state.hasUnsavedChanges {
                    Button {
                        state.discardChanges()
                    } label: {
                        Text("撤销修改")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(RimeTheme.textSecondary(colorScheme))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(Capsule().fill(RimeTheme.recessed(colorScheme)))
                    }
                    .buttonStyle(.plain)
                }

                if state.installation.isSquirrelInstalled {
                    Button {
                        state.triggerDeployOnly()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 11, weight: .semibold))
                            Text("仅重新部署")
                                .font(.system(size: 12, weight: .medium))
                        }
                        .foregroundColor(RimeTheme.textPrimary(colorScheme))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(RimeTheme.recessed(colorScheme)))
                    }
                    .buttonStyle(.plain)
                    .disabled(state.isDeploying)

                    Button {
                        state.saveAndDeploy()
                    } label: {
                        HStack(spacing: 6) {
                            if state.isDeploying {
                                ProgressView()
                                    .controlSize(.small)
                                    .scaleEffect(0.75)
                            } else {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 12.5, weight: .semibold))
                            }
                            Text(state.isDeploying ? "正在部署…" : "保存并重新部署")
                                .font(.system(size: 12.5, weight: .semibold))
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 7.5)
                        .background(
                            Capsule().fill(
                                state.isDeploying
                                    ? RimeTheme.ctaGreenFill.opacity(0.65)
                                    : RimeTheme.ctaGreenFill
                            )
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(state.isDeploying)
                } else {
                    Button {
                        state.saveOnlyWithoutDeploy()
                    } label: {
                        Text("仅保存配置")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(RimeTheme.textPrimary(colorScheme))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(Capsule().fill(RimeTheme.recessed(colorScheme)))
                    }
                    .buttonStyle(.plain)

                    Button {
                        squirrelInstaller.openSheetAndCheck(isInstalled: false, localVersion: "")
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.down.circle.fill")
                                .font(.system(size: 12.5, weight: .semibold))
                            Text("一键安装鼠须管")
                                .font(.system(size: 12.5, weight: .semibold))
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 7.5)
                        .background(Capsule().fill(RimeTheme.ctaGreenFill))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(RimeTheme.card(colorScheme))
        }
    }
}

private struct SidebarNavRow: View {
    @Environment(\.colorScheme) private var colorScheme
    let tab: RimeNavTab
    let isSelected: Bool
    let badgeText: String?
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: tab.icon)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(isSelected
                        ? RimeTheme.greenText(colorScheme)
                        : RimeTheme.textSecondary(colorScheme))
                    .frame(width: 18)

                Text(tab.rawValue)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                    .foregroundColor(isSelected
                        ? RimeTheme.textPrimary(colorScheme)
                        : RimeTheme.textSecondary(colorScheme))

                Spacer()

                if let badgeText {
                    Text(badgeText)
                        .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                        .foregroundColor(isSelected
                            ? RimeTheme.greenText(colorScheme)
                            : RimeTheme.textTertiary(colorScheme))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(
                            Capsule().fill(
                                isSelected
                                    ? RimeTheme.greenText(colorScheme).opacity(colorScheme == .dark ? 0.16 : 0.12)
                                    : RimeTheme.recessed(colorScheme)
                            )
                        )
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(rowBackground)
                    .shadow(
                        color: isSelected && colorScheme == .light ? Color.black.opacity(0.04) : .clear,
                        radius: 3,
                        y: 1
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(isSelected ? RimeTheme.hairline(colorScheme) : .clear, lineWidth: 0.5)
            )
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
    }

    private var rowBackground: Color {
        if isSelected { return RimeTheme.card(colorScheme) }
        if isHovered { return RimeTheme.hoverFill(colorScheme) }
        return .clear
    }
}
