import AppKit
import SwiftUI

struct MainWindowView: View {
    @EnvironmentObject private var state: AppState
    @State private var deepCleanCategoryFilter: JunkCategory? = nil
    @State private var hoveredTab: NavigationTab? = nil

    var body: some View {
        ZStack {
            HStack(spacing: 0) {
                sidebar
                    .frame(width: 210)
                    .frame(maxHeight: .infinity)
                    .background(Color.black.opacity(0.22))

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
                .animation(.spring(response: 0.35, dampingFraction: 0.82), value: state.bannerMessage)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(AtmosphericCanvas(tab: state.selectedTab))

            if state.isCleaning, let prog = state.cleanProgress {
                cleaningOverlay(prog)
                    .transition(.opacity.combined(with: .scale(scale: 0.95)))
                    .zIndex(30)
            }

            if let cel = state.celebrationResult {
                CelebrationOverlay(reclaimedText: cel.reclaimed, subtitle: cel.subtitle) {
                    withAnimation(.easeOut(duration: 0.22)) {
                        state.celebrationResult = nil
                    }
                }
                .transition(.opacity)
                .zIndex(40)
            }
        }
        .animation(.spring(response: 0.28, dampingFraction: 0.85), value: state.isCleaning)
        .preferredColorScheme(.dark)
        .ignoresSafeArea(.container, edges: .top)
        .onAppear {
            state.refreshDiskStatus()
            if !state.hasScannedJunk && !state.isScanningJunk {
                state.runSmartScan()
            }
        }
    }

    // MARK: - CleanMyMac Translucent Glass Sidebar

    private var sidebar: some View {
        VStack(spacing: 0) {
            Spacer().frame(height: 34)

            // Brand Header with glowing emblem
            HStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [Color(red: 0.08, green: 0.88, blue: 0.90), Color(red: 0.32, green: 0.44, blue: 1.0)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 32, height: 32)
                        .shadow(color: Color.cyan.opacity(0.45), radius: 8, y: 2)
                    Image(systemName: "sparkles")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.white)
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text("CleanLens")
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    Text("Mac 智能养护与清理")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.white.opacity(0.58))
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 12)

            // Clean Borderless Disk + RAM Status
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Text(state.diskStatus.volumeName)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.82))
                        .lineLimit(1)
                    Spacer()
                    Text(ByteFmt.compactGB(state.diskStatus.rawFreeBytes))
                        .font(.caption.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(state.diskStatus.healthColor)
                }

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.10))
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [state.diskStatus.healthColor, Color(red: 0.98, green: 0.34, blue: 0.62)],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(width: max(8, geo.size.width * state.diskStatus.usedFraction))
                    }
                }
                .frame(height: 5)

                HStack {
                    Text("内存 \(Int(state.memoryStatus.usedFraction * 100))%")
                        .font(.system(size: 10.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.50))
                    Spacer()
                    Text(state.diskStatus.statusLabel)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(state.diskStatus.healthColor.opacity(0.9))
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .padding(.bottom, 8)

            // Navigation Orbs (flexible height so footer ALWAYS stays fully visible at any window height!)
            ScrollView(showsIndicators: false) {
                VStack(spacing: 4) {
                    ForEach(NavigationTab.allCases) { tab in
                        sidebarRow(tab)
                    }
                }
                .padding(.horizontal, 10)
            }
            .frame(maxHeight: .infinity)

            // Footer: Sound Toggle + Deletion Mode (Always pinned cleanly inside bottom edge!)
            HStack(spacing: 8) {
                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.72)) {
                        state.deletionMode = (state.deletionMode == .moveToTrash) ? .permanentDelete : .moveToTrash
                    }
                    SoundCue.playTick()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: state.deletionMode.icon)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(state.deletionMode == .moveToTrash ? Color(red: 0.25, green: 0.92, blue: 0.68) : Color(red: 1.0, green: 0.42, blue: 0.48))
                        Text(state.deletionMode.shortLabel)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.82))
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Color.white.opacity(0.07)))
                }
                .buttonStyle(.plain)
                .help("点击切换「移至废纸篓」或「彻底删除」")

                Spacer()

                Button {
                    state.soundEnabled.toggle()
                    if state.soundEnabled { SoundCue.playTick() }
                } label: {
                    Image(systemName: state.soundEnabled ? "speaker.wave.2.fill" : "speaker.slash.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(state.soundEnabled ? 0.78 : 0.36))
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
                .help(state.soundEnabled ? "已开启交互提示音（点击静音）" : "已静音（点击开启）")
            }
            .padding(.horizontal, 14)
            .padding(.top, 8)
            .padding(.bottom, 14)
        }
    }

    private func sidebarRow(_ tab: NavigationTab) -> some View {
        let isSelected = (state.selectedTab == tab)
        let isHovered = (hoveredTab == tab)
        let atm = TabAtmosphere.forTab(tab)

        return Button {
            SoundCue.playTick()
            withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) {
                state.selectedTab = tab
            }
        } label: {
            HStack(spacing: 11) {
                // Iconic CleanMyMac glowing glossy icon sphere
                ZStack {
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: isSelected ? atm.orbColors : [tab.accent.opacity(0.32), tab.accent.opacity(0.16)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 28, height: 28)
                        .shadow(color: isSelected ? (atm.orbColors.first ?? tab.accent).opacity(0.55) : .clear, radius: 6, y: 2)
                    Image(systemName: tab.icon)
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(isSelected ? .white : .white.opacity(0.85))
                }

                Text(tab.rawValue)
                    .font(.system(size: 13.5, weight: isSelected ? .bold : .medium, design: .rounded))
                    .foregroundStyle(isSelected ? .white : .white.opacity(0.76))

                Spacer()

                if let badge = sidebarBadge(for: tab) {
                    Text(badge)
                        .font(.system(size: 10.5, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(
                            Capsule().fill(isSelected ? Color.white.opacity(0.22) : Color.white.opacity(0.09))
                        )
                        .foregroundStyle(.white.opacity(isSelected ? 1.0 : 0.72))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(
                        isSelected
                            ? Color.white.opacity(0.13)
                            : (isHovered ? Color.white.opacity(0.06) : Color.clear)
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
        HStack(spacing: 10) {
            Image(systemName: warning ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(warning ? .orange : Color(red: 0.25, green: 0.94, blue: 0.72))
            Text(text)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 6)
            if let actionTitle = state.bannerActionTitle, let handler = state.bannerActionHandler {
                Button {
                    handler()
                } label: {
                    Text(actionTitle)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(warning ? Color.orange : Color.mint))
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
                    .foregroundStyle(.white.opacity(0.65))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Color(red: 0.12, green: 0.14, blue: 0.22).opacity(0.95))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder((warning ? Color.orange : Color.mint).opacity(0.42), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.32), radius: 18, y: 6)
        .frame(maxWidth: 620)
    }

    private func cleaningOverlay(_ progress: CleanProgress) -> some View {
        ZStack {
            Color.black.opacity(0.48)
                .ignoresSafeArea()
            VStack(spacing: 13) {
                ProgressView()
                    .controlSize(.large)
                    .tint(.mint)

                Text("正在为你清理释放空间...")
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)

                Text(progress.currentItemName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineLimit(1)

                if !progress.subDetail.isEmpty {
                    Text(progress.subDetail)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.68))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: 320)
                }

                ProgressView(
                    value: Double(progress.completed),
                    total: Double(max(1, progress.total))
                )
                .tint(Color(red: 0.24, green: 0.92, blue: 0.74))
                .frame(width: 300)

                HStack {
                    Text("\(progress.completed) / \(progress.total) 项")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.68))
                    Spacer()
                    Text("磁盘可用 \(ByteFmt.compactGB(progress.liveDiskFreeBytes))")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color(red: 0.34, green: 0.84, blue: 1.0))
                    Spacer()
                    Text("\(state.deletionMode == .moveToTrash ? "已移废纸篓" : "已释放") \(ByteFmt.string(progress.reclaimedSoFar))")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Color(red: 0.30, green: 0.96, blue: 0.76))
                }
                .monospacedDigit()
                .frame(width: 300)

                Button {
                    state.cancelCurrentClean()
                } label: {
                    Text("取消剩余任务")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.80))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(Color.white.opacity(0.12)))
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
            }
            .padding(26)
            .background(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Color(red: 0.12, green: 0.14, blue: 0.24).opacity(0.94))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.22), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.42), radius: 28, y: 12)
        }
    }
}
