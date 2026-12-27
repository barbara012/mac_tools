import IcedAmericanoCore
import SwiftUI
import UniformTypeIdentifiers

enum DockTab: String, CaseIterable, Identifiable {
    case overview = "概览"
    case policies = "策略"
    case activity = "活动"
    case profiles = "配置"
    case tools = "工具"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .overview: return "cup.and.saucer.fill"
        case .policies: return "arrow.triangle.branch"
        case .activity: return "waveform.path.ecg"
        case .profiles: return "doc.text.fill"
        case .tools: return "slider.horizontal.3"
        }
    }

    var shortcutKey: KeyEquivalent {
        switch self {
        case .overview: return "1"
        case .policies: return "2"
        case .activity: return "3"
        case .profiles: return "4"
        case .tools: return "5"
        }
    }
}

struct MainWindowView: View {
    @Bindable var state: AppState
    @Environment(\.colorScheme) private var scheme

    @State private var selectedTab: DockTab = .overview
    @State private var mountedTabs: Set<DockTab> = [.overview]
    @State private var isDropTargeted = false
    @Namespace private var dockNamespace
    @Namespace private var modeNamespace

    var body: some View {
        ZStack {
            // Layer 0: Isolated atmospheric mesh (avoids 1Hz root MainWindowView invalidation!)
            AtmosphereLayerView(state: state)

            // Layer 1: Lazy-mounted & preserved tab stack (ZERO view tear-down or blur-transition stutter!)
            ZStack {
                if mountedTabs.contains(.overview) {
                    OverviewView(
                        state: state,
                        isActiveTab: selectedTab == .overview,
                        onOpenPolicies: { switchTab(.policies) },
                        onOpenActivity: { switchTab(.activity) },
                        onOpenProfiles: { switchTab(.profiles) },
                        onOpenTools: { switchTab(.tools) }
                    )
                    .opacity(selectedTab == .overview ? 1 : 0)
                    .allowsHitTesting(selectedTab == .overview)
                    .zIndex(selectedTab == .overview ? 1 : 0)
                }
                if mountedTabs.contains(.policies) {
                    PoliciesView(state: state)
                        .opacity(selectedTab == .policies ? 1 : 0)
                        .allowsHitTesting(selectedTab == .policies)
                        .zIndex(selectedTab == .policies ? 1 : 0)
                }
                if mountedTabs.contains(.activity) {
                    ActivityView(state: state, isActiveTab: selectedTab == .activity)
                        .opacity(selectedTab == .activity ? 1 : 0)
                        .allowsHitTesting(selectedTab == .activity)
                        .zIndex(selectedTab == .activity ? 1 : 0)
                }
                if mountedTabs.contains(.profiles) {
                    ProfilesRulesView(state: state)
                        .opacity(selectedTab == .profiles ? 1 : 0)
                        .allowsHitTesting(selectedTab == .profiles)
                        .zIndex(selectedTab == .profiles ? 1 : 0)
                }
                if mountedTabs.contains(.tools) {
                    NetworkToolsView(state: state)
                        .opacity(selectedTab == .tools ? 1 : 0)
                        .allowsHitTesting(selectedTab == .tools)
                        .zIndex(selectedTab == .tools ? 1 : 0)
                }
            }
            .transaction { $0.animation = nil }
            .ignoresSafeArea(.container, edges: .top)

            // Layer 2 & 3: Floating Top Command Strip (inline with macOS traffic lights!) & Bottom Liquid Glass Dock
            VStack(spacing: 0) {
                topCommandStrip
                    .frame(height: 36)
                    .padding(.top, 8)

                if let toast = state.toastMessage {
                    Text(toast)
                        .font(.system(size: 12.5, weight: .semibold))
                        .padding(.horizontal, 18)
                        .padding(.vertical, 8.5)
                        .nativeLiquidGlass(in: Capsule())
                        .shadow(color: Color.black.opacity(0.16), radius: 14, y: 6)
                        .padding(.top, 8)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }

                Spacer()

                floatingLiquidDock
                    .padding(.bottom, 16)
            }
            .ignoresSafeArea(.container, edges: .top)
            .animation(.spring(response: 0.30, dampingFraction: 0.78), value: state.toastMessage)

            // Hidden Cmd+1..Cmd+5 shortcuts
            HStack(spacing: 0) {
                ForEach(DockTab.allCases) { tab in
                    Button("") { switchTab(tab) }
                        .keyboardShortcut(tab.shortcutKey, modifiers: .command)
                }
            }
            .frame(width: 0, height: 0)
            .opacity(0)

            // Drag & Drop Magnetic Portal Overlay
            if isDropTargeted {
                ZStack {
                    Color.black.opacity(0.34).ignoresSafeArea()
                    VStack(spacing: 12) {
                        Image(systemName: "arrow.down.doc.fill")
                            .font(.system(size: 38, weight: .semibold))
                            .foregroundStyle(BrandColors.accentElectric)
                        Text("松手即刻导入配置文件")
                            .font(.system(size: 17, weight: .bold))
                        Text("支持 .conf 与 YAML 格式，自动解析节点与分流规则")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 36)
                    .padding(.vertical, 28)
                    .nativeLiquidGlass(in: RoundedRectangle(cornerRadius: 28, style: .continuous))
                    .shadow(color: Color.black.opacity(0.28), radius: 28, y: 12)
                }
                .transition(.opacity)
                .zIndex(80)
            }
        }
        .frame(minWidth: 920, minHeight: 620)
        .onAppear {
            state.isActivityTabActive = (selectedTab == .activity)
        }
        .onDisappear {
            state.isActivityTabActive = false
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            guard let provider = providers.first else { return false }
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                let resolvedURL: URL? = {
                    if let url = item as? URL { return url }
                    if let data = item as? Data { return URL(dataRepresentation: data, relativeTo: nil) }
                    return nil
                }()
                if let url = resolvedURL {
                    Task { @MainActor in
                        state.importProfileFromFile(url)
                    }
                }
            }
            return true
        }
    }

    private func switchTab(_ tab: DockTab) {
        mountedTabs.insert(tab)
        state.isActivityTabActive = (tab == .activity)
        // Animate only the Dock Liquid Glass lens with a crisp spring; keep page swap instantaneous (zero blur jank)!
        withAnimation(.spring(response: 0.25, dampingFraction: 0.78)) {
            selectedTab = tab
        }
    }

    // MARK: - Top Floating Liquid Glass Command Strip (Vertically Centered with Traffic Lights & Dead-Centered Axis!)

    private var topCommandStrip: some View {
        ZStack {
            // Right Anchor (clean empty left beside traffic lights!)
            HStack(spacing: 8) {
                Spacer()

                IcedAmericanoTopUpdatePill(updater: state.updater)

                Button {
                    state.copyTerminalProxyCommand()
                } label: {
                    Image(systemName: "terminal")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 30, height: 30)
                        .nativeLiquidGlass(in: Circle(), interactive: true)
                }
                .buttonStyle(TactileScaleButtonStyle(scale: 0.90))
                .help("一键复制终端代理环境变量")

                // Single-chevron clean Profile Glass Pill (moved from left to right; duplicate speed badge removed)
                HStack(spacing: 8) {
                    AppIconBadge(size: 22)
                    Menu {
                        ForEach(state.profiles) { p in
                            Button {
                                state.selectProfile(p.id)
                            } label: {
                                if p.id == state.activeProfile.id {
                                    Label(p.name, systemImage: "checkmark")
                                } else {
                                    Text(p.name)
                                }
                            }
                        }
                        Divider()
                        Button("管理与导入配置…") { switchTab(.profiles) }
                    } label: {
                        Text(state.activeProfile.name)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }
                .padding(.leading, 7)
                .padding(.trailing, 10)
                .padding(.vertical, 5)
                .nativeLiquidGlass(in: Capsule(), interactive: true)
            }
            .padding(.trailing, 24)

            // Center: MATHEMATICALLY DEAD-CENTER Outbound Mode Capsule (perfectly aligned with Bottom Dock!)
            HStack(spacing: 2) {
                ForEach(OutboundMode.allCases) { mode in
                    let isSel = state.settings.outboundMode == mode
                    Button {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.72)) {
                            state.setOutboundMode(mode)
                        }
                    } label: {
                        Text(mode.label)
                            .font(.system(size: 12, weight: isSel ? .semibold : .medium))
                            .foregroundStyle(isSel ? .primary : .secondary)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 5.5)
                            .background {
                                if isSel {
                                    Capsule()
                                        .fill(scheme == .dark ? Color.black.opacity(0.46) : Color.black.opacity(0.085))
                                        .matchedGeometryEffect(id: "mode_pill", in: modeNamespace)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .nativeLiquidGlass(in: Capsule())
        }
    }

    // MARK: - Bottom-Center Floating macOS 27 Liquid Glass Dock

    private var floatingLiquidDock: some View {
        HStack(spacing: 4) {
            ForEach(DockTab.allCases) { tab in
                let isSelected = selectedTab == tab
                Button {
                    switchTab(tab)
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: tab.icon)
                            .font(.system(size: 13.5, weight: .semibold))
                            .scaleEffect(isSelected ? 1.08 : 1.0)
                        Text(tab.rawValue)
                            .font(.system(size: 12.5, weight: isSelected ? .bold : .medium))
                        if tab == .activity {
                            DockActivityCountBadge(state: state, isSelected: isSelected)
                        }
                    }
                    .foregroundStyle(isSelected ? .primary : .secondary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9.5)
                    .background {
                        if isSelected {
                            Capsule()
                                .fill(BrandColors.controlActive(scheme))
                                .matchedGeometryEffect(id: "dock_lens", in: dockNamespace)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(TactileScaleButtonStyle(scale: 0.95))
            }
        }
        .padding(5)
        .nativeLiquidGlass(in: Capsule())
        .shadow(
            color: Color.black.opacity(scheme == .dark ? 0.34 : 0.10),
            radius: 16,
            x: 0,
            y: 6
        )
    }
}

private struct IcedAmericanoTopUpdatePill: View {
    @ObservedObject var updater: MacToolsUpdater

    var body: some View {
        if let rel = updater.status.availableRelease {
            Button {
                updater.presentUpdateWindow()
            } label: {
                HStack(spacing: 5) {
                    Circle()
                        .fill(BrandColors.accentGreen)
                        .frame(width: 6, height: 6)
                    Text("更新 v\(rel.version)")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(BrandColors.accentGreen)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(BrandColors.accentGreen.opacity(0.14), in: Capsule())
            }
            .buttonStyle(TactileScaleButtonStyle(scale: 0.94))
            .help("发现新版本 \(rel.displayVersion)，点击应用内一键更新")
        }
    }
}

// MARK: - Isolated High-Frequency Telemetry Leaf Views (Zero Root Re-evaluation!)

private struct AtmosphereLayerView: View {
    let state: AppState

    private var throughputTier: Int {
        guard state.isRunning else { return 0 }
        let bytesPerSec = state.currentTraffic.downBytesPerSec + state.currentTraffic.upBytesPerSec
        if bytesPerSec < 50 * 1024 { return 1 }
        if bytesPerSec < 1024 * 1024 { return 2 }
        if bytesPerSec < 10 * 1024 * 1024 { return 3 }
        return 4
    }

    var body: some View {
        AmbientAtmosphereCanvas(
            isRunning: state.isRunning,
            throughputTier: throughputTier
        )
        .equatable()
    }
}

private struct DockActivityCountBadge: View {
    let state: AppState
    let isSelected: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if state.isRunning && !state.activeConnections.isEmpty {
            Text("\(state.activeConnections.count)")
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(isSelected ? BrandColors.accentBlue : .secondary)
                .padding(.horizontal, 5.5)
                .padding(.vertical, 1)
                .background(
                    Capsule().fill(isSelected ? BrandColors.accentBlue.opacity(0.18) : BrandColors.pill(scheme))
                )
        }
    }
}
