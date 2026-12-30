import AppKit
import RimeStudioCore
import SwiftUI

struct SyncBackupView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var state: RimeStudioState
    @ObservedObject var squirrelInstaller: SquirrelInstaller

    private static let dateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return df
    }()

    var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 14) {
                headerSection
                directoryOverviewCard
                squirrelRuntimeCard
                syncSettingsCard
                backupSnapshotsCard
            }
            .padding(.horizontal, 24)
            .padding(.top, 28)
            .padding(.bottom, 24)
        }
    }

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("同步与历史备份")
                .font(.system(size: 20, weight: .bold))
                .foregroundColor(RimeTheme.textPrimary(colorScheme))
            Text("每次保存部署前都会自动保留历史快照，支持随时一键回滚与用户词库同步")
                .font(.system(size: 12.5))
                .foregroundColor(RimeTheme.textSecondary(colorScheme))
        }
    }

    private var directoryOverviewCard: some View {
        HStack(spacing: 14) {
            statTile(
                title: "鼠须管版本",
                value: state.installation.distributionVersion.isEmpty ? "未检测" : "v\(state.installation.distributionVersion)",
                sub: state.installation.rimeVersion.isEmpty ? "Squirrel" : "librime \(state.installation.rimeVersion)"
            )
            statTile(
                title: "用户目录占用",
                value: ByteCountFormatter.string(fromByteCount: state.userDirSizeBytes, countStyle: .file),
                sub: "\(state.userFileCount) 个文件"
            )
            statTile(
                title: "历史快照数",
                value: "\(state.backups.count) 份",
                sub: "最多自动保留 30 份"
            )
        }
    }

    private func statTile(title: String, value: String, sub: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundColor(RimeTheme.textSecondary(colorScheme))
            Text(value)
                .font(.system(size: 18, weight: .bold).monospacedDigit())
                .foregroundColor(RimeTheme.textPrimary(colorScheme))
            Text(sub)
                .font(.system(size: 11))
                .foregroundColor(RimeTheme.textTertiary(colorScheme))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .rimeCard()
    }

    private var squirrelRuntimeCard: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill((state.installation.isSquirrelInstalled
                        ? RimeTheme.greenText(colorScheme)
                        : RimeTheme.amberText(colorScheme)).opacity(colorScheme == .dark ? 0.16 : 0.11))
                    .frame(width: 40, height: 40)
                Image(systemName: state.installation.isSquirrelInstalled ? "keyboard.fill" : "square.and.arrow.down.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(state.installation.isSquirrelInstalled
                        ? RimeTheme.greenText(colorScheme)
                        : RimeTheme.amberText(colorScheme))
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    Text("鼠须管输入法本体（rime/squirrel）")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(RimeTheme.textPrimary(colorScheme))
                    Text(squirrelInstaller.isInputSourceEnabled ? "输入法已启用" : (state.installation.isSquirrelInstalled ? "待启用" : "未安装"))
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(squirrelInstaller.isInputSourceEnabled
                            ? RimeTheme.greenText(colorScheme)
                            : RimeTheme.amberText(colorScheme))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(
                            Capsule().fill((squirrelInstaller.isInputSourceEnabled
                                ? RimeTheme.greenText(colorScheme)
                                : RimeTheme.amberText(colorScheme)).opacity(colorScheme == .dark ? 0.16 : 0.11))
                        )
                }
                Text(state.installation.isSquirrelInstalled
                    ? "支持直接从 GitHub 官方 Release 检查新版、校验 SHA-256 与 Apple 签名并一键覆盖更新"
                    : "首次使用？应用内一键下载安装官方签名 .pkg，装完直接配置主题与雾凇拼音")
                    .font(.system(size: 11.5))
                    .foregroundColor(RimeTheme.textSecondary(colorScheme))
            }

            Spacer()

            if state.installation.isSquirrelInstalled && !squirrelInstaller.isInputSourceEnabled {
                Button("键盘设置") {
                    squirrelInstaller.openKeyboardInputSourcesSettings()
                }
                .buttonStyle(.plain)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundColor(RimeTheme.textPrimary(colorScheme))
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(Capsule().fill(RimeTheme.recessed(colorScheme)))
            }

            Button {
                squirrelInstaller.openSheetAndCheck(
                    isInstalled: state.installation.isSquirrelInstalled,
                    localVersion: state.installation.distributionVersion
                )
            } label: {
                Text(state.installation.isSquirrelInstalled
                    ? (squirrelInstaller.status.hasActionableUpdate ? "更新鼠须管" : "检查本体更新")
                    : "一键安装鼠须管")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 6.5)
                    .background(Capsule().fill(RimeTheme.ctaGreenFill))
            }
            .buttonStyle(.plain)
        }
        .padding(16)
        .rimeCard()
    }

    private var syncSettingsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("用户词库同步目录（installation.yaml → sync_dir）")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(RimeTheme.textPrimary(colorScheme))
                    Text("可将 sync_dir 指向 iCloud Drive 或网盘文件夹，在多台 Mac 之间无缝同步个人词频")
                        .font(.system(size: 11.5))
                        .foregroundColor(RimeTheme.textSecondary(colorScheme))
                }
                Spacer()
                Button {
                    state.triggerSyncUserData()
                } label: {
                    HStack(spacing: 5) {
                        if state.isSyncing {
                            ProgressView().controlSize(.small).scaleEffect(0.75)
                        } else {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        Text(state.isSyncing ? "同步中…" : "立即同步用户词库")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 6.5)
                    .background(Capsule().fill(RimeTheme.ctaGreenFill))
                }
                .buttonStyle(.plain)
                .disabled(state.isSyncing)
            }

            HStack(spacing: 8) {
                TextField("~/Library/Rime/sync", text: $state.syncDirDraft)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12, design: .monospaced))

                Button("选择目录…") {
                    chooseSyncDirectory()
                }
                .buttonStyle(.bordered)

                Button("设为 iCloud") {
                    let icloud = FileManager.default.homeDirectoryForCurrentUser
                        .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs/RimeSync")
                    state.syncDirDraft = icloud.path
                    state.showToast("已填入 iCloud 同步目录，点击右下角「保存并重新部署」生效")
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(16)
        .rimeCard()
    }

    private var backupSnapshotsCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("自动备份快照（一键回滚）")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(RimeTheme.textPrimary(colorScheme))
                    Text("保存在 ~/Library/Application Support/RimeStudio/Backups")
                        .font(.system(size: 11.5))
                        .foregroundColor(RimeTheme.textSecondary(colorScheme))
                }
                Spacer()
                Button {
                    do {
                        if try state.manager.createBackup(reason: "手动创建的配置快照") != nil {
                            state.backups = state.manager.listBackups()
                            state.showToast("已手动创建配置快照")
                        } else {
                            state.showToast("~/Library/Rime 尚无 custom 配置文件可备份", isError: true)
                        }
                    } catch {
                        state.showToast("创建快照失败：\(error.localizedDescription)", isError: true)
                    }
                } label: {
                    Text("立即创建快照")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(RimeTheme.textPrimary(colorScheme))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5.5)
                        .background(Capsule().fill(RimeTheme.recessed(colorScheme)))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 10)

            if state.backups.isEmpty {
                Text("尚无历史快照。当你第一次点击「保存并重新部署」或安装雾凇拼音时，系统会自动留存旧版本备份。")
                    .font(.system(size: 12.5))
                    .foregroundColor(RimeTheme.textSecondary(colorScheme))
                    .padding(.horizontal, 16)
                    .padding(.bottom, 16)
            } else {
                ForEach(Array(state.backups.enumerated()), id: \.element.id) { idx, snap in
                    if idx > 0 {
                        Rectangle()
                            .fill(RimeTheme.separator(colorScheme))
                            .frame(height: 0.5)
                            .padding(.leading, 16)
                    }
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 8) {
                                Text(snap.reason)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundColor(RimeTheme.textPrimary(colorScheme))
                                Text(Self.dateFormatter.string(from: snap.createdAt))
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundColor(RimeTheme.textTertiary(colorScheme))
                            }
                            Text("包含：\(snap.files.joined(separator: "、"))")
                                .font(.system(size: 11.5))
                                .foregroundColor(RimeTheme.textSecondary(colorScheme))
                        }

                        Spacer()

                        Button {
                            NSWorkspace.shared.open(snap.directoryURL)
                        } label: {
                            Text("访达查看")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundColor(RimeTheme.textSecondary(colorScheme))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4.5)
                                .background(Capsule().fill(RimeTheme.recessed(colorScheme)))
                        }
                        .buttonStyle(.plain)

                        Button {
                            state.restoreBackup(snap)
                        } label: {
                            Text("恢复并部署")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundColor(RimeTheme.greenText(colorScheme))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4.5)
                                .background(
                                    Capsule().fill(RimeTheme.greenText(colorScheme).opacity(colorScheme == .dark ? 0.16 : 0.11))
                                )
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                }
            }
        }
        .padding(.bottom, 6)
        .rimeCard()
    }

    private func chooseSyncDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.title = "选择 Rime 用户词库同步目录"
        if panel.runModal() == .OK, let url = panel.url {
            state.syncDirDraft = url.path
        }
    }
}
