import SwiftUI

struct HistorySafetyView: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        HistorySafetyContent(updater: state.updater)
    }
}

private struct HistorySafetyContent: View {
    @EnvironmentObject private var state: AppState
    @ObservedObject var updater: AppUpdater

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 20) {
                Text("记录与安全")
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)

                HStack(spacing: 14) {
                    kpiCard(
                        title: "累计已释放空间",
                        value: ByteFmt.string(state.totalHistoryReclaimedBytes),
                        icon: "sparkles",
                        color: ProDark.safeGreen
                    )
                    kpiCard(
                        title: "历史清理次数",
                        value: "\(state.history.count) 次",
                        icon: "clock.arrow.circlepath",
                        color: ProDark.manualGray
                    )
                    kpiCard(
                        title: "完全磁盘访问权限",
                        value: state.hasFullDiskAccess ? "已授予" : "未授予",
                        icon: state.hasFullDiskAccess ? "checkmark.shield.fill" : "exclamationmark.shield.fill",
                        color: state.hasFullDiskAccess ? ProDark.safeGreen : ProDark.reviewAmber
                    )
                }

                // Version & In-App Update Card
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text("CleanLens \(updater.currentDisplayVersion)")
                                .font(.system(size: 14, weight: .semibold, design: .rounded))
                                .foregroundStyle(ProDark.textPrimary)
                                .monospacedDigit()
                            if let release = updater.status.availableRelease {
                                Text("可更新至 \(release.displayVersion)")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(ProDark.safeGreen)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 2.5)
                                    .background(Capsule().fill(ProDark.safeGreen.opacity(0.14)))
                            }
                        }
                        Text(updateStatusSubtitle)
                            .font(.caption)
                            .foregroundStyle(ProDark.textSecondary)
                    }

                    Spacer()

                    if updater.status.availableRelease != nil {
                        Button {
                            SoundCue.playTick()
                            updater.showUpdateSheet = true
                        } label: {
                            Label("一键下载更新", systemImage: "arrow.down.circle.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 13)
                                .padding(.vertical, 6.5)
                                .background(Capsule().fill(ProDark.safeGreenFill))
                        }
                        .buttonStyle(.plain)
                    } else {
                        Button {
                            SoundCue.playTick()
                            updater.checkForUpdates(manual: true)
                            updater.showUpdateSheet = true
                        } label: {
                            Label(updater.status == .checking ? "检查中..." : "检查更新", systemImage: "arrow.triangle.2.circlepath")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(ProDark.textPrimary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6.5)
                                .background(Capsule().fill(ProDark.controlFill))
                        }
                        .buttonStyle(.plain)
                        .disabled(updater.status.isBusy)
                    }
                }
                .padding(16)
                .glassCard(cornerRadius: 14, opacity: 0.08)

                // Safety Guardrails Card
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Label("内置不可逾越安全护栏", systemImage: "lock.shield.fill")
                            .font(.headline)
                            .foregroundStyle(.white)
                        Spacer()
                        Button {
                            state.openFullDiskAccessSettings()
                        } label: {
                            Text("打开系统磁盘权限设置")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(Color.white.opacity(0.14)))
                        }
                        .buttonStyle(.plain)
                    }

                    Text("CleanLens 引擎在删除前会执行强路径校验：永远禁止删除根目录、/System、/Applications 本体、Apple 系统内置应用、CleanLens 自身、用户主目录、文稿/桌面/图片根文件夹、钥匙串（Keychains）及 .ssh 密钥。卸载第三方应用时会先安全退出运行中进程、使用 launchctl bootout 停用后台自启服务，再同步清理 16+ 处关联文件。")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.72))
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 12) {
                        Text("默认清理策略：")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.white.opacity(0.88))

                        HStack(spacing: 4) {
                            ForEach(DeletionMode.allCases) { mode in
                                let active = (state.deletionMode == mode)
                                Button {
                                    SoundCue.playTick()
                                    state.deletionMode = mode
                                } label: {
                                    Text(mode.rawValue)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(active ? (mode == .permanentDelete ? ProDark.destructiveRed : ProDark.textPrimary) : ProDark.textSecondary)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(Capsule().fill(active ? ProDark.controlActive : Color.clear))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(2.5)
                        .background(Capsule().fill(ProDark.controlFill))
                    }
                }
                .padding(20)
                .glassCard(cornerRadius: 18, opacity: 0.08)

                // Timeline
                VStack(alignment: .leading, spacing: 10) {
                    Text("最近清理记录")
                        .font(.headline)
                        .foregroundStyle(.white)

                    if state.history.isEmpty {
                        ContentUnavailableView(
                            "暂无清理记录",
                            systemImage: "tray",
                            description: Text("执行一次深度清理或应用卸载后，这里会自动记录实测释放的磁盘体积。")
                        )
                        .frame(maxWidth: .infinity, minHeight: 180)
                    } else {
                        VStack(spacing: 8) {
                            ForEach(state.history) { record in
                                HStack(spacing: 12) {
                                    ZStack {
                                        Circle()
                                            .fill((record.mode == .moveToTrash ? ProDark.safeGreen : ProDark.destructiveRed).opacity(0.14))
                                            .frame(width: 34, height: 34)
                                        Image(systemName: record.mode.icon)
                                            .font(.subheadline.weight(.bold))
                                            .foregroundStyle(record.mode == .moveToTrash ? ProDark.safeGreen : ProDark.destructiveRed)
                                    }

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(record.summary)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(ProDark.textPrimary)
                                        Text("\(ByteFmt.relativeDate(record.date)) · \(record.mode.shortLabel)" + (record.failedCount > 0 ? " · \(record.failedCount) 项跳过" : ""))
                                            .font(.caption)
                                            .foregroundStyle(ProDark.textSecondary)
                                    }

                                    Spacer()

                                    Text("+\(ByteFmt.string(record.reclaimedBytes))")
                                        .font(.system(size: 14, weight: .bold, design: .rounded))
                                        .monospacedDigit()
                                        .foregroundStyle(ProDark.safeGreen)
                                }
                                .padding(13)
                                .glassCard(cornerRadius: 13, opacity: 0.07)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 26)
            .padding(.top, 24)
            .padding(.bottom, 26)
        }
    }

    private func kpiCard(title: String, value: String, icon: String, color: Color) -> some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(color.opacity(0.20))
                    .frame(width: 42, height: 42)
                Image(systemName: icon)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(color)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.62))
                Text(value)
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .monospacedDigit()
            }
            Spacer()
        }
        .padding(16)
        .frame(maxWidth: .infinity)
        .glassCard(cornerRadius: 16, opacity: 0.08)
    }

    private var updateStatusSubtitle: String {
        switch updater.status {
        case .idle:
            return "每 24 小时自动检查 GitHub Releases 最新版本，支持应用内 SHA-256 校验与一键替换重启"
        case .checking:
            return "正在检查最新版本..."
        case .upToDate(let date):
            return "当前已是最新版本（检查于 \(ByteFmt.relativeDate(date))）"
        case .available(let r, _, _):
            return "新版本 \(r.displayVersion) 已发布（\(ByteFmt.string(r.sizeBytes))），支持应用内一键更新"
        case .downloading(_, let p, _, _):
            return "正在下载更新（\(Int(p * 100))%）..."
        case .verifying:
            return "正在校验安装包 SHA-256..."
        case .installing(_, let detail):
            return detail
        case .failed(let msg, _, _):
            return msg
        }
    }
}
