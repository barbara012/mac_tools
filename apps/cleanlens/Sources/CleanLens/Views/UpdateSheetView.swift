import AppKit
import SwiftUI

/// Calm Apple Pro Dark In-App Update Sheet (Download -> SHA-256 Verify -> Atomic Replace & Relaunch)
struct UpdateSheetView: View {
    @ObservedObject var updater: AppUpdater

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(ProDark.safeGreen.opacity(0.14))
                        .frame(width: 38, height: 38)
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(ProDark.safeGreen)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(headerTitle)
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                        .foregroundStyle(ProDark.textPrimary)
                    Text("当前版本 \(updater.currentDisplayVersion)")
                        .font(.caption)
                        .foregroundStyle(ProDark.textSecondary)
                        .monospacedDigit()
                }

                Spacer()

                if !updater.status.isBusy {
                    Button {
                        updater.showUpdateSheet = false
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(ProDark.textSecondary)
                            .frame(width: 26, height: 26)
                            .background(Circle().fill(ProDark.controlFill))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 16)

            // Dynamic Status Body
            VStack(alignment: .leading, spacing: 14) {
                switch updater.status {
                case .idle, .checking:
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small).tint(ProDark.safeGreen)
                        Text("正在从 GitHub Releases 检查最新版本...")
                            .font(.subheadline)
                            .foregroundStyle(ProDark.textSecondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(ProDark.cardElevated))

                case .upToDate(let checkedAt):
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(ProDark.safeGreen)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("当前已是最新版本")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(ProDark.textPrimary)
                            Text("检查时间：\(ByteFmt.relativeDate(checkedAt))")
                                .font(.caption)
                                .foregroundStyle(ProDark.textSecondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(ProDark.cardElevated))

                case .available(let release, let releaseTag, _):
                    releaseDetailCard(release, releaseTag: releaseTag)
                    Text("点击下方按钮后，CleanLens 会在应用内静默下载安装包、校验 SHA-256 指纹、自动解除隔离属性并替换重启，无需手动拖拽。")
                        .font(.caption)
                        .foregroundStyle(ProDark.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                case .downloading(let release, let progress, let written, let total):
                    releaseDetailCard(release, releaseTag: nil)
                    VStack(alignment: .leading, spacing: 7) {
                        HStack {
                            Text("正在下载 \(release.dmg)...")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(ProDark.textPrimary)
                            Spacer()
                            Text("\(ByteFmt.string(written)) / \(ByteFmt.string(total))  (\(Int(progress * 100))%)")
                                .font(.caption.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(ProDark.safeGreen)
                        }
                        ProgressView(value: progress)
                            .tint(ProDark.safeGreen)
                    }
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(ProDark.cardElevated))

                case .verifying(let release):
                    releaseDetailCard(release, releaseTag: nil)
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small).tint(ProDark.safeGreen)
                        Text("正在校验安装包 SHA-256 完整性指纹...")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(ProDark.textPrimary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(ProDark.cardElevated))

                case .installing(let release, let detail):
                    releaseDetailCard(release, releaseTag: nil)
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small).tint(ProDark.safeGreen)
                        Text(detail)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(ProDark.textPrimary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(ProDark.cardElevated))

                case .failed(let message, let release, _):
                    if let release {
                        releaseDetailCard(release, releaseTag: nil)
                    }
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(ProDark.reviewAmber)
                            .padding(.top, 2)
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(ProDark.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(ProDark.reviewAmber.opacity(0.12)))
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 18)

            Rectangle().fill(ProDark.hairline).frame(height: 0.5)

            // Footer Actions
            HStack(spacing: 10) {
                footerButtons
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 13)
            .background(ProDark.dockBg)
        }
        .frame(width: 470)
        .background(ProDark.cardBg)
        .preferredColorScheme(.dark)
    }

    private var headerTitle: String {
        switch updater.status {
        case .available(let r, _, _): return "发现新版本 \(r.displayVersion)"
        case .downloading: return "正在下载更新"
        case .verifying: return "正在校验安装包"
        case .installing: return "正在安装并重启"
        case .upToDate: return "软件更新"
        case .failed: return "更新遇到问题"
        case .idle, .checking: return "检查软件更新"
        }
    }

    private func releaseDetailCard(_ release: RemoteAppRelease, releaseTag: String?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("目标版本")
                    .font(.caption)
                    .foregroundStyle(ProDark.textSecondary)
                Spacer()
                Text(release.displayVersion)
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(ProDark.safeGreen)
                if let tag = releaseTag, !tag.isEmpty, tag != "latest" {
                    Text(tag)
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(ProDark.textSecondary)
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(ProDark.controlFill))
                }
            }

            HStack {
                Text("安装包体积")
                    .font(.caption)
                    .foregroundStyle(ProDark.textSecondary)
                Spacer()
                Text("\(release.dmg) · \(ByteFmt.string(release.sizeBytes))")
                    .font(.caption.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(ProDark.textPrimary)
            }

            HStack {
                Text("SHA-256 指纹")
                    .font(.caption)
                    .foregroundStyle(ProDark.textSecondary)
                Spacer()
                Text("\(release.sha256.prefix(12))…\(release.sha256.suffix(8))")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(ProDark.textTertiary)
            }
        }
        .padding(13)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(ProDark.cardElevated))
    }

    @ViewBuilder
    private var footerButtons: some View {
        switch updater.status {
        case .available(_, _, let releaseURL):
            Button {
                updater.skipAvailableUpdate()
            } label: {
                Text("忽略此版本")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(ProDark.textSecondary)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(ProDark.controlFill))
            }
            .buttonStyle(.plain)

            if let url = URL(string: releaseURL) {
                Button {
                    NSWorkspace.shared.open(url)
                } label: {
                    Text("查看说明")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(ProDark.textSecondary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(ProDark.controlFill))
                }
                .buttonStyle(.plain)
            }

            Spacer()

            Button {
                SoundCue.playTick()
                updater.downloadAndInstallAvailableUpdate()
            } label: {
                Label("一键下载并更新", systemImage: "arrow.down.circle.fill")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 7.5)
                    .background(Capsule().fill(ProDark.safeGreenFill))
            }
            .buttonStyle(.plain)

        case .downloading:
            Spacer()
            Button {
                updater.cancelActiveUpdate()
            } label: {
                Text("取消下载")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(ProDark.textPrimary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(ProDark.controlFill))
            }
            .buttonStyle(.plain)

        case .verifying, .installing, .checking:
            Spacer()
            Text("请稍候，完成后将自动重启应用")
                .font(.caption2)
                .foregroundStyle(ProDark.textTertiary)

        case .failed(_, let release, let releaseURL):
            if let raw = releaseURL, let url = URL(string: raw) {
                Button {
                    NSWorkspace.shared.open(url)
                } label: {
                    Text("前往 Release 页面")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(ProDark.textSecondary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(ProDark.controlFill))
                }
                .buttonStyle(.plain)
            }
            Spacer()
            Button {
                updater.showUpdateSheet = false
            } label: {
                Text("关闭")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(ProDark.textPrimary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(ProDark.controlFill))
            }
            .buttonStyle(.plain)

            Button {
                if let release, let urlStr = releaseURL {
                    updater.status = .available(release, releaseTag: "latest", releaseURL: urlStr)
                    updater.downloadAndInstallAvailableUpdate()
                } else {
                    updater.checkForUpdates(manual: true)
                }
            } label: {
                Text("重试")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(ProDark.safeGreenFill))
            }
            .buttonStyle(.plain)

        case .idle, .upToDate:
            Spacer()
            Button {
                updater.checkForUpdates(manual: true)
            } label: {
                Text("重新检查")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(ProDark.textSecondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(ProDark.controlFill))
            }
            .buttonStyle(.plain)

            Button {
                updater.showUpdateSheet = false
            } label: {
                Text("完成")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(ProDark.textPrimary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(ProDark.controlActive))
            }
            .buttonStyle(.plain)
        }
    }
}
