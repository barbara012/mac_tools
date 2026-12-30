import AppKit
import RimeStudioCore
import SwiftUI

struct SquirrelSetupSheet: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var state: RimeStudioState
    @ObservedObject var installer: SquirrelInstaller

    private var isInstalled: Bool {
        state.installation.isSquirrelInstalled
    }

    private var localVersion: String {
        state.installation.distributionVersion
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(headerTint.opacity(colorScheme == .dark ? 0.18 : 0.12))
                        .frame(width: 40, height: 40)
                    Image(systemName: headerIcon)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundColor(headerTint)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(headerTitle)
                        .font(.system(size: 15.5, weight: .bold))
                        .foregroundColor(RimeTheme.textPrimary(colorScheme))
                    Text(headerSubtitle)
                        .font(.system(size: 11.5))
                        .foregroundColor(RimeTheme.textSecondary(colorScheme))
                        .monospacedDigit()
                }

                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.top, 20)
            .padding(.bottom, 14)

            // Main content
            VStack(alignment: .leading, spacing: 12) {
                environmentChecklistCard
                statusCard
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 16)

            Rectangle()
                .fill(RimeTheme.hairline(colorScheme))
                .frame(height: 0.5)

            // Footer actions
            HStack(spacing: 10) {
                footerButtons
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(RimeTheme.sidebar(colorScheme))
        }
        .frame(width: 490)
        .background(RimeTheme.canvas(colorScheme))
    }

    // MARK: - Header Helpers

    private var headerIcon: String {
        switch installer.status {
        case .completed: return "checkmark.seal.fill"
        case .failed: return "exclamationmark.triangle.fill"
        default: return isInstalled ? "arrow.down.circle.fill" : "square.and.arrow.down.fill"
        }
    }

    private var headerTint: Color {
        switch installer.status {
        case .failed: return RimeTheme.amberText(colorScheme)
        default: return RimeTheme.greenText(colorScheme)
        }
    }

    private var headerTitle: String {
        switch installer.status {
        case .available(let r, let isFirst):
            return isFirst ? "安装鼠须管输入法 \(r.displayVersion)" : "鼠须管有新版本 \(r.displayVersion)"
        case .downloading:
            return "正在下载鼠须管官方安装包"
        case .verifying:
            return "正在校验官方安装包安全签名"
        case .installing:
            return "正在安装鼠须管输入法"
        case .waitingManualInstaller:
            return "请在系统安装向导中完成安装"
        case .completed(let r, let wasUpgrade, _):
            return wasUpgrade ? "鼠须管已更新至 \(r.displayVersion)" : "鼠须管 \(r.displayVersion) 安装完成"
        case .failed:
            return "安装或检查遇到问题"
        case .upToDate:
            return "鼠须管输入法环境管理"
        case .idle, .checking:
            return isInstalled ? "检查鼠须管官方更新" : "获取鼠须管官方安装包"
        }
    }

    private var headerSubtitle: String {
        if isInstalled {
            let ver = localVersion.isEmpty ? "已安装" : "当前本机 v\(localVersion)"
            return "\(ver) · 来源 github.com/rime/squirrel"
        }
        return "直接从官方 GitHub Releases 下载 Apple 签名 .pkg，无需命令行"
    }

    // MARK: - 2-Step Readiness Checklist

    private var environmentChecklistCard: some View {
        HStack(spacing: 12) {
            readinessStep(
                step: "1",
                title: isInstalled ? "已安装本体" : "安装鼠须管本体",
                detail: isInstalled
                    ? (localVersion.isEmpty ? "/Library/Input Methods" : "Squirrel v\(localVersion)")
                    : "官方签名 .pkg",
                done: isInstalled
            )

            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(RimeTheme.textTertiary(colorScheme))

            readinessStep(
                step: "2",
                title: installer.isInputSourceEnabled ? "已启用输入法" : "在系统启用输入法",
                detail: installer.isInputSourceEnabled ? "键盘输入源就绪" : "系统设置 → 键盘",
                done: installer.isInputSourceEnabled
            )
        }
        .padding(12)
        .rimeCard()
    }

    private func readinessStep(step: String, title: String, detail: String, done: Bool) -> some View {
        HStack(spacing: 9) {
            ZStack {
                Circle()
                    .fill(done
                        ? RimeTheme.greenText(colorScheme).opacity(colorScheme == .dark ? 0.2 : 0.14)
                        : RimeTheme.recessed(colorScheme))
                    .frame(width: 24, height: 24)
                if done {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundColor(RimeTheme.greenText(colorScheme))
                } else {
                    Text(step)
                        .font(.system(size: 11, weight: .bold).monospacedDigit())
                        .foregroundColor(RimeTheme.textSecondary(colorScheme))
                }
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(RimeTheme.textPrimary(colorScheme))
                Text(detail)
                    .font(.system(size: 10.5))
                    .foregroundColor(RimeTheme.textSecondary(colorScheme))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Dynamic Status Card

    @ViewBuilder
    private var statusCard: some View {
        switch installer.status {
        case .idle, .checking:
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("正在从 GitHub (rime/squirrel) 查询最新官方版本…")
                    .font(.system(size: 12.5))
                    .foregroundColor(RimeTheme.textSecondary(colorScheme))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .rimeCard()

        case .upToDate(_, let latest):
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(RimeTheme.greenText(colorScheme))
                    Text("当前鼠须管已是最新官方版本（\(latest.displayVersion)）")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(RimeTheme.textPrimary(colorScheme))
                }
                releaseMetadataRows(latest)

                if !installer.isInputSourceEnabled {
                    enableInputSourceGuideBox
                }
            }
            .padding(14)
            .rimeCard()

        case .available(let latest, let isFirstInstall):
            VStack(alignment: .leading, spacing: 10) {
                releaseMetadataRows(latest)
                Text(isFirstInstall
                    ? "点击下方按钮将自动下载官方 Apple 签名 .pkg，校验 SHA-256 指纹与开发者签名后一键安装到系统输入法目录。"
                    : "点击下方按钮将自动下载并校验官方新版 .pkg 覆盖升级；升级完成后如输入法未切换，可注销重新登录 macOS 生效。")
                    .font(.system(size: 11.5))
                    .foregroundColor(RimeTheme.textSecondary(colorScheme))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)
            .rimeCard()

        case .downloading(let latest, let progress, let written, let total):
            VStack(alignment: .leading, spacing: 10) {
                releaseMetadataRows(latest)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("正在下载 \(latest.assetName)…")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(RimeTheme.textPrimary(colorScheme))
                        Spacer()
                        Text("\(formatBytes(written)) / \(formatBytes(total)) (\(Int(progress * 100))%)")
                            .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                            .foregroundColor(RimeTheme.greenText(colorScheme))
                    }
                    ProgressView(value: progress)
                        .tint(RimeTheme.ctaGreenFill)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(RimeTheme.recessed(colorScheme)))
            }
            .padding(14)
            .rimeCard()

        case .verifying(let latest, let detail), .installing(let latest, let detail):
            VStack(alignment: .leading, spacing: 10) {
                releaseMetadataRows(latest)
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(detail)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(RimeTheme.textPrimary(colorScheme))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(RimeTheme.recessed(colorScheme)))
            }
            .padding(14)
            .rimeCard()

        case .waitingManualInstaller(let latest, _):
            VStack(alignment: .leading, spacing: 10) {
                releaseMetadataRows(latest)
                Text("已用 macOS 系统安装器打开校验通过的官方安装包。完成向导后点击右下角「我已完成安装」，RimeStudio 将自动检测并刷新配置。")
                    .font(.system(size: 12))
                    .foregroundColor(RimeTheme.textSecondary(colorScheme))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)
            .rimeCard()

        case .completed(let latest, let wasUpgrade, let enabled):
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(RimeTheme.greenText(colorScheme))
                    Text(wasUpgrade
                        ? "已成功覆盖升级到鼠须管 \(latest.displayVersion)"
                        : "已成功安装鼠须管 \(latest.displayVersion) 到系统输入法目录")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(RimeTheme.textPrimary(colorScheme))
                }

                if enabled {
                    Text("已检测到鼠须管输入法处于启用状态。现在可以在 RimeStudio 中自由挑选主题或一键安装「雾凇拼音」了！")
                        .font(.system(size: 12))
                        .foregroundColor(RimeTheme.textSecondary(colorScheme))
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    enableInputSourceGuideBox
                }

                if wasUpgrade {
                    Text("提示：鼠须管官方建议在跨版本升级后注销并重新登录 macOS，以确保系统输入法进程完全加载新内核。")
                        .font(.system(size: 11))
                        .foregroundColor(RimeTheme.textTertiary(colorScheme))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(14)
            .rimeCard()

        case .failed(let message, let latest):
            VStack(alignment: .leading, spacing: 10) {
                if let latest {
                    releaseMetadataRows(latest)
                }
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 12))
                        .foregroundColor(RimeTheme.amberText(colorScheme))
                        .padding(.top, 2)
                    Text(message)
                        .font(.system(size: 12))
                        .foregroundColor(RimeTheme.textPrimary(colorScheme))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(RimeTheme.amberText(colorScheme).opacity(colorScheme == .dark ? 0.14 : 0.10))
                )
            }
            .padding(14)
            .rimeCard()
        }
    }

    private func releaseMetadataRows(_ release: SquirrelOfficialRelease) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("官方最新版本")
                    .font(.system(size: 11.5))
                    .foregroundColor(RimeTheme.textSecondary(colorScheme))
                Spacer()
                Text(release.displayVersion)
                    .font(.system(size: 12.5, weight: .bold).monospacedDigit())
                    .foregroundColor(RimeTheme.greenText(colorScheme))
            }
            HStack {
                Text("安装包文件")
                    .font(.system(size: 11.5))
                    .foregroundColor(RimeTheme.textSecondary(colorScheme))
                Spacer()
                let sizeLabel = release.sizeBytes > 0 ? " · \(formatBytes(release.sizeBytes))" : ""
                Text("\(release.assetName)\(sizeLabel)")
                    .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                    .foregroundColor(RimeTheme.textPrimary(colorScheme))
            }
            if let sha = release.sha256 {
                HStack {
                    Text("SHA-256 校验")
                        .font(.system(size: 11.5))
                        .foregroundColor(RimeTheme.textSecondary(colorScheme))
                    Spacer()
                    Text("\(sha.prefix(12))…\(sha.suffix(8))")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(RimeTheme.textSecondary(colorScheme))
                }
            }
        }
    }

    private var enableInputSourceGuideBox: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("最后一步：启用鼠须管输入法")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(RimeTheme.amberText(colorScheme))
            Text("前往「系统设置 → 键盘 → 文字输入（编辑）→ 左下角 + → 简体中文 → 鼠须管」添加后即可使用。若列表中暂未出现，请注销并重新登录 macOS。")
                .font(.system(size: 11.5))
                .foregroundColor(RimeTheme.textSecondary(colorScheme))
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Button {
                    let ok = installer.tryEnableSquirrelInputSource()
                    if ok {
                        state.showToast("已成功启用鼠须管输入法！")
                    } else {
                        installer.openKeyboardInputSourcesSettings()
                    }
                } label: {
                    Text("一键尝试启用")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5.5)
                        .background(Capsule().fill(RimeTheme.ctaGreenFill))
                }
                .buttonStyle(.plain)

                Button {
                    installer.openKeyboardInputSourcesSettings()
                } label: {
                    Text("打开键盘设置…")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(RimeTheme.textPrimary(colorScheme))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5.5)
                        .background(Capsule().fill(RimeTheme.recessed(colorScheme)))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(RimeTheme.amberText(colorScheme).opacity(colorScheme == .dark ? 0.12 : 0.08))
        )
    }

    // MARK: - Footer Buttons

    @ViewBuilder
    private var footerButtons: some View {
        switch installer.status {
        case .available(let release, let isFirst):
            if let url = URL(string: release.releaseURL) {
                Button("GitHub 发布页") {
                    NSWorkspace.shared.open(url)
                }
                .buttonStyle(.plain)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundColor(RimeTheme.textSecondary(colorScheme))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Capsule().fill(RimeTheme.recessed(colorScheme)))
            }

            Spacer()

            Button("关闭") { dismiss() }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(RimeTheme.textSecondary(colorScheme))
                .padding(.horizontal, 12)
                .padding(.vertical, 6.5)
                .background(Capsule().fill(RimeTheme.recessed(colorScheme)))

            Button {
                installer.downloadAndInstall(
                    release: release,
                    isUpgrade: !isFirst,
                    onCompleteReload: { state.reloadFromDisk() }
                )
            } label: {
                Label(isFirst ? "一键下载并安装" : "一键下载并更新", systemImage: "arrow.down.circle.fill")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 15)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(RimeTheme.ctaGreenFill))
            }
            .buttonStyle(.plain)

        case .downloading:
            Spacer()
            Button("取消下载") {
                installer.cancelActiveOperation(isInstalled: isInstalled)
            }
            .buttonStyle(.plain)
            .font(.system(size: 12, weight: .semibold))
            .foregroundColor(RimeTheme.textPrimary(colorScheme))
            .padding(.horizontal, 14)
            .padding(.vertical, 6.5)
            .background(Capsule().fill(RimeTheme.recessed(colorScheme)))

        case .idle:
            Spacer()
            Button("关闭") { dismiss() }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(RimeTheme.textSecondary(colorScheme))
                .padding(.horizontal, 12)
                .padding(.vertical, 6.5)
                .background(Capsule().fill(RimeTheme.recessed(colorScheme)))
            Button("检查官方版本") {
                installer.checkLatestRelease(isInstalled: isInstalled, localVersion: localVersion, manual: true)
            }
            .buttonStyle(.plain)
            .font(.system(size: 12, weight: .semibold))
            .foregroundColor(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 6.5)
            .background(Capsule().fill(RimeTheme.ctaGreenFill))

        case .verifying, .installing, .checking:
            Spacer()
            Text("请稍候，正在执行官方安装包校验与安装…")
                .font(.system(size: 11.5))
                .foregroundColor(RimeTheme.textSecondary(colorScheme))

        case .waitingManualInstaller(let release, _):
            Button("重新打开安装包") {
                installer.openCachedPkgInSystemInstaller(release: release)
            }
            .buttonStyle(.plain)
            .font(.system(size: 11.5, weight: .medium))
            .foregroundColor(RimeTheme.textSecondary(colorScheme))
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(Capsule().fill(RimeTheme.recessed(colorScheme)))

            Spacer()

            Button {
                installer.confirmManualInstallFinished(
                    release: release,
                    wasUpgrade: isInstalled,
                    onCompleteReload: { state.reloadFromDisk() }
                )
            } label: {
                Text("我已完成安装，刷新状态")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(RimeTheme.ctaGreenFill))
            }
            .buttonStyle(.plain)

        case .upToDate(_, let release):
            Button("覆盖重装 \(release.displayVersion)") {
                installer.downloadAndInstall(
                    release: release,
                    isUpgrade: true,
                    onCompleteReload: { state.reloadFromDisk() }
                )
            }
            .buttonStyle(.plain)
            .font(.system(size: 11.5, weight: .medium))
            .foregroundColor(RimeTheme.textSecondary(colorScheme))
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(Capsule().fill(RimeTheme.recessed(colorScheme)))

            Spacer()

            Button("重新检查") {
                installer.checkLatestRelease(isInstalled: isInstalled, localVersion: localVersion, manual: true)
            }
            .buttonStyle(.plain)
            .font(.system(size: 12, weight: .medium))
            .foregroundColor(RimeTheme.textSecondary(colorScheme))
            .padding(.horizontal, 12)
            .padding(.vertical, 6.5)
            .background(Capsule().fill(RimeTheme.recessed(colorScheme)))

            Button("完成") { dismiss() }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(RimeTheme.textPrimary(colorScheme))
                .padding(.horizontal, 15)
                .padding(.vertical, 6.5)
                .background(Capsule().fill(RimeTheme.recessed(colorScheme)))

        case .completed:
            if !installer.isInputSourceEnabled {
                Button("重新检测输入法") {
                    if installer.refreshInputSourceStatus() {
                        state.showToast("已检测到鼠须管输入法处于启用状态")
                    }
                }
                .buttonStyle(.plain)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundColor(RimeTheme.textSecondary(colorScheme))
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(Capsule().fill(RimeTheme.recessed(colorScheme)))
            }
            Spacer()
            Button("开始配置鼠须管") { dismiss() }
                .buttonStyle(.plain)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundColor(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 7)
                .background(Capsule().fill(RimeTheme.ctaGreenFill))

        case .failed(_, let release):
            if let release, installer.lastDownloadedPkgURL != nil {
                Button("改用系统安装器打开 .pkg") {
                    installer.openCachedPkgInSystemInstaller(release: release)
                }
                .buttonStyle(.plain)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundColor(RimeTheme.textSecondary(colorScheme))
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(Capsule().fill(RimeTheme.recessed(colorScheme)))
            } else {
                Button("前往官方下载页") {
                    NSWorkspace.shared.open(SquirrelReleaseHelper.latestWebURL)
                }
                .buttonStyle(.plain)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundColor(RimeTheme.textSecondary(colorScheme))
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(Capsule().fill(RimeTheme.recessed(colorScheme)))
            }

            Spacer()

            Button("关闭") { dismiss() }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(RimeTheme.textSecondary(colorScheme))
                .padding(.horizontal, 12)
                .padding(.vertical, 6.5)
                .background(Capsule().fill(RimeTheme.recessed(colorScheme)))

            Button("重试") {
                if let release, installer.lastDownloadedPkgURL != nil {
                    installer.retryInstallFromCachedPkg(
                        release: release,
                        isUpgrade: isInstalled,
                        onCompleteReload: { state.reloadFromDisk() }
                    )
                } else {
                    installer.checkLatestRelease(isInstalled: isInstalled, localVersion: localVersion, manual: true)
                }
            }
            .buttonStyle(.plain)
            .font(.system(size: 12, weight: .semibold))
            .foregroundColor(.white)
            .padding(.horizontal, 15)
            .padding(.vertical, 6.5)
            .background(Capsule().fill(RimeTheme.ctaGreenFill))
        }
    }

    private func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, bytes), countStyle: .file)
    }
}
