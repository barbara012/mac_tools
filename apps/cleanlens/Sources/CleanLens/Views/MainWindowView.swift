import AppKit
import SwiftUI

struct MainWindowView: View {
    @EnvironmentObject private var state: AppState
    @State private var deepCleanCategoryFilter: JunkCategory? = nil
    @State private var hoveredTab: NavigationTab? = nil

    var body: some View {
        MainWindowContent(
            updater: state.updater,
            deepCleanCategoryFilter: $deepCleanCategoryFilter,
            hoveredTab: $hoveredTab
        )
    }
}

private struct MainWindowContent: View {
    @EnvironmentObject private var state: AppState
    @ObservedObject var updater: AppUpdater
    @Binding var deepCleanCategoryFilter: JunkCategory?
    @Binding var hoveredTab: NavigationTab?

    var body: some View {
        ZStack {
            HStack(spacing: 0) {
                sidebar
                    .frame(width: 214)
                    .frame(maxHeight: .infinity)
                    .background(ProDark.sidebarBg)
                    .overlay(alignment: .trailing) {
                        Rectangle()
                            .fill(ProDark.hairline)
                            .frame(width: 0.5)
                    }

                ZStack(alignment: .top) {
                    detailContent
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                    if let msg = state.bannerMessage {
                        toastBanner(msg, warning: state.bannerIsWarning)
                            .padding(.top, 14)
                            .padding(.horizontal, 20)
                            .transition(.move(edge: .top).combined(with: .opacity))
                            .zIndex(20)
                    }
                }
                .animation(.spring(response: 0.32, dampingFraction: 0.84), value: state.bannerMessage)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(AtmosphericCanvas(tab: state.selectedTab))

            if state.isCleaning, let prog = state.cleanProgress {
                cleaningOverlay(prog)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                    .zIndex(30)
            }

            if let cel = state.celebrationResult {
                CelebrationOverlay(reclaimedText: cel.reclaimed, subtitle: cel.subtitle) {
                    withAnimation(.easeOut(duration: 0.2)) {
                        state.celebrationResult = nil
                    }
                }
                .transition(.opacity)
                .zIndex(40)
            }
        }
        .animation(.spring(response: 0.25, dampingFraction: 0.86), value: state.isCleaning)
        .preferredColorScheme(.dark)
        .ignoresSafeArea(.container, edges: .top)
        .sheet(isPresented: $updater.showUpdateSheet) {
            UpdateSheetView(updater: updater)
        }
        .onAppear {
            state.refreshDiskStatus()
            if !state.hasScannedJunk && !state.isScanningJunk {
                state.runSmartScan()
            }
        }
    }

    // MARK: - Borderless Tonal Sidebar

    private var sidebar: some View {
        VStack(spacing: 0) {
            Spacer().frame(height: 36)

            // Minimal brand header (zero borders!)
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.white.opacity(0.06))
                        .frame(width: 28, height: 28)
                    VStack(spacing: 2.5) {
                        Capsule().fill(ProDark.safeGreen).frame(width: 13, height: 2.2)
                        Capsule().fill(ProDark.reviewAmber).frame(width: 13, height: 2.2)
                        Capsule().fill(ProDark.manualGray).frame(width: 13, height: 2.2)
                    }
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text("CleanLens")
                        .font(.system(size: 14.5, weight: .bold, design: .rounded))
                        .foregroundStyle(ProDark.textPrimary)
                    Text("Mac 空间与系统数据")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(ProDark.textTertiary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 12)

            // Borderless tonal Disk + RAM summary
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Text(state.diskStatus.volumeName)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(ProDark.textSecondary)
                        .lineLimit(1)
                    Spacer()
                    Text(ByteFmt.compactGB(state.diskStatus.rawFreeBytes))
                        .font(.caption.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(state.diskStatus.healthColor)
                }

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(ProDark.trackMuted)
                        Capsule()
                            .fill(state.diskStatus.healthColor)
                            .frame(width: max(6, geo.size.width * state.diskStatus.usedFraction))
                    }
                }
                .frame(height: 4)

                HStack {
                    Text("内存 \(Int(state.memoryStatus.usedFraction * 100))%")
                        .font(.system(size: 10, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(ProDark.textTertiary)
                    Spacer()
                    Text(state.diskStatus.statusLabel)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(state.diskStatus.healthColor.opacity(0.88))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.white.opacity(0.035))
            )
            .padding(.horizontal, 12)
            .padding(.bottom, 10)

            // Borderless Navigation Rows
            ScrollView(showsIndicators: false) {
                VStack(spacing: 2) {
                    ForEach(NavigationTab.allCases) { tab in
                        sidebarRow(tab)
                    }
                }
                .padding(.horizontal, 10)
            }
            .frame(maxHeight: .infinity)

            if let available = updater.status.availableRelease {
                Button {
                    SoundCue.playTick()
                    updater.showUpdateSheet = true
                } label: {
                    HStack(spacing: 7) {
                        Circle()
                            .fill(ProDark.safeGreen)
                            .frame(width: 6.5, height: 6.5)
                        Text("发现新版本 v\(available.version)")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(ProDark.safeGreen)
                            .lineLimit(1)
                        Spacer()
                        Image(systemName: "arrow.down.circle")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(ProDark.safeGreen)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(ProDark.safeGreen.opacity(0.11)))
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 12)
                .padding(.bottom, 6)
            }

            // Clean Footer (borderless tonal controls)
            HStack(spacing: 8) {
                Button {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.78)) {
                        state.deletionMode = (state.deletionMode == .moveToTrash) ? .permanentDelete : .moveToTrash
                    }
                    SoundCue.playTick()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: state.deletionMode.icon)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(state.deletionMode == .moveToTrash ? ProDark.safeGreen : ProDark.destructiveRed)
                        Text(state.deletionMode.shortLabel)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(ProDark.textPrimary)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5.5)
                    .background(Capsule().fill(ProDark.controlFill))
                }
                .buttonStyle(.plain)
                .help("点击切换「移至废纸篓」或「彻底删除」")

                Spacer()

                Button {
                    state.soundEnabled.toggle()
                    if state.soundEnabled { SoundCue.playTick() }
                } label: {
                    Image(systemName: state.soundEnabled ? "speaker.wave.2.fill" : "speaker.slash.fill")
                        .font(.system(size: 11.5))
                        .foregroundStyle(state.soundEnabled ? ProDark.textSecondary : ProDark.textTertiary)
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
                .help(state.soundEnabled ? "已开启提示音（点击静音）" : "已静音（点击开启）")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
        }
    }

    private func sidebarRow(_ tab: NavigationTab) -> some View {
        let isSelected = (state.selectedTab == tab)
        let isHovered = (hoveredTab == tab)

        return Button {
            SoundCue.playTick()
            withAnimation(.easeInOut(duration: 0.14)) {
                state.selectedTab = tab
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: tab.icon)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? ProDark.textPrimary : ProDark.textSecondary)
                    .frame(width: 20, alignment: .center)

                Text(tab.rawValue)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? ProDark.textPrimary : ProDark.textSecondary)
                    .lineLimit(1)

                Spacer(minLength: 4)

                if let badge = sidebarBadge(for: tab) {
                    Text(badge)
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize()
                        .foregroundStyle(isSelected ? ProDark.textPrimary : ProDark.textTertiary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        isSelected
                            ? Color.white.opacity(0.10)
                            : (isHovered ? Color.white.opacity(0.045) : Color.clear)
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            hoveredTab = inside ? tab : (hoveredTab == tab ? nil : hoveredTab)
        }
    }

    private func sidebarBadge(for tab: NavigationTab) -> String? {
        switch tab {
        case .deepClean:
            return state.totalJunkBytes > 0 ? ByteFmt.compactGB(state.totalJunkBytes) : nil
        case .uninstaller:
            return state.hasScannedApps ? "\(state.installedApps.count)" : nil
        case .wechatSpace:
            return state.wechatAccessState == .ready && state.wechatTotalBytes > 0 ? ByteFmt.compactGB(state.wechatTotalBytes) : nil
        case .installers:
            let total = state.installerFiles.reduce(0) { $0 + $1.sizeBytes }
            return state.hasScannedInstallers && total > 0 ? ByteFmt.compactGB(total) : nil
        default:
            return nil
        }
    }

    @ViewBuilder
    private var detailContent: some View {
        switch state.selectedTab {
        case .overview:
            OverviewView(onSelectCategory: { category in
                deepCleanCategoryFilter = category
                state.selectedTab = .deepClean
            })
        case .deepClean:
            DeepCleanerView(selectedCategory: $deepCleanCategoryFilter)
        case .uninstaller:
            AppUninstallerView()
        case .spaceLens:
            SpaceLensView()
        case .wechatSpace:
            WeChatSpaceView()
        case .installers:
            InstallersView()
        case .history:
            HistorySafetyView()
        }
    }

    // MARK: - Overlays

    private func toastBanner(_ text: String, warning: Bool) -> some View {
        let accent = warning ? ProDark.reviewAmber : ProDark.safeGreen
        return HStack(spacing: 10) {
            Image(systemName: warning ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(accent)
            Text(text)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(ProDark.textPrimary)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 6)
            if let actionTitle = state.bannerActionTitle, let handler = state.bannerActionHandler {
                Button {
                    handler()
                } label: {
                    Text(actionTitle)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.black.opacity(0.9))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(accent))
                }
                .buttonStyle(.plain)
                .fixedSize()
            }
            Button {
                state.bannerMessage = nil
                state.bannerActionTitle = nil
                state.bannerActionHandler = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(ProDark.textSecondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(ProDark.cardElevated)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(accent.opacity(0.32), lineWidth: 0.5)
        )
        .shadow(color: .black.opacity(0.45), radius: 18, y: 6)
        .frame(maxWidth: 640)
    }

    private func cleaningOverlay(_ progress: CleanProgress) -> some View {
        ZStack {
            Color.black.opacity(0.58)
                .ignoresSafeArea()
            VStack(spacing: 13) {
                ProgressView()
                    .controlSize(.large)
                    .tint(ProDark.safeGreen)

                Text("正在执行安全清理...")
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .foregroundStyle(ProDark.textPrimary)

                Text(progress.currentItemName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(ProDark.textPrimary)
                    .lineLimit(1)

                if !progress.subDetail.isEmpty {
                    Text(progress.subDetail)
                        .font(.caption)
                        .foregroundStyle(ProDark.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: 320)
                }

                ProgressView(
                    value: Double(progress.completed),
                    total: Double(max(1, progress.total))
                )
                .tint(ProDark.safeGreen)
                .frame(width: 300)

                HStack {
                    Text("\(progress.completed) / \(progress.total) 项")
                        .font(.caption)
                        .foregroundStyle(ProDark.textSecondary)
                    Spacer()
                    Text("可用 \(ByteFmt.compactGB(progress.liveDiskFreeBytes))")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(ProDark.textPrimary)
                    Spacer()
                    Text("\(state.deletionMode == .moveToTrash ? "已移废纸篓" : "已释放") \(ByteFmt.string(progress.reclaimedSoFar))")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(ProDark.safeGreen)
                }
                .monospacedDigit()
                .frame(width: 300)

                Button {
                    state.cancelCurrentClean()
                } label: {
                    Text("取消剩余任务")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(ProDark.textSecondary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(ProDark.controlFill))
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
            }
            .padding(26)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(ProDark.cardBg)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(ProDark.hairlineStrong, lineWidth: 0.5)
            )
            .shadow(color: .black.opacity(0.55), radius: 28, y: 12)
        }
    }
}
