import SwiftUI

struct HistorySafetyView: View {
    @EnvironmentObject private var state: AppState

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
                        color: Color(red: 0.24, green: 0.94, blue: 0.72)
                    )
                    kpiCard(
                        title: "历史清理次数",
                        value: "\(state.history.count) 次",
                        icon: "clock.arrow.circlepath",
                        color: Color(red: 0.26, green: 0.76, blue: 1.0)
                    )
                    kpiCard(
                        title: "完全磁盘访问权限",
                        value: state.hasFullDiskAccess ? "已授予" : "未授予",
                        icon: state.hasFullDiskAccess ? "checkmark.shield.fill" : "exclamationmark.shield.fill",
                        color: state.hasFullDiskAccess ? Color(red: 0.24, green: 0.94, blue: 0.72) : .orange
                    )
                }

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
                                        .foregroundStyle(.white.opacity(active ? 1.0 : 0.65))
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(Capsule().fill(active ? (mode == .permanentDelete ? Color.red.opacity(0.85) : Color.white.opacity(0.22)) : Color.clear))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(3)
                        .background(Capsule().fill(Color.white.opacity(0.08)))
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
                                            .fill((record.mode == .moveToTrash ? Color.mint : Color.pink).opacity(0.20))
                                            .frame(width: 34, height: 34)
                                        Image(systemName: record.mode.icon)
                                            .font(.subheadline.weight(.bold))
                                            .foregroundStyle(record.mode == .moveToTrash ? Color(red: 0.24, green: 0.94, blue: 0.72) : Color(red: 1.0, green: 0.42, blue: 0.52))
                                    }

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(record.summary)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.white)
                                        Text("\(ByteFmt.relativeDate(record.date)) · \(record.mode.shortLabel)" + (record.failedCount > 0 ? " · \(record.failedCount) 项跳过" : ""))
                                            .font(.caption)
                                            .foregroundStyle(.white.opacity(0.56))
                                    }

                                    Spacer()

                                    Text("+\(ByteFmt.string(record.reclaimedBytes))")
                                        .font(.system(size: 14.5, weight: .bold, design: .rounded))
                                        .monospacedDigit()
                                        .foregroundStyle(Color(red: 0.30, green: 0.96, blue: 0.76))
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
}
