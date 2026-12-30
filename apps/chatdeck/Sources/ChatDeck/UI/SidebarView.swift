import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct SidebarView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var orchestrator: WindowOrchestrator
    @ObservedObject var store: SettingsStore
    @ObservedObject var badgeMonitor: DockBadgeMonitor

    let onOpenAppPicker: () -> Void
    let onOpenSettings: () -> Void

    @State private var draggedAppID: UUID?

    var body: some View {
        ZStack {
            // Solid opaque mac_tools canvas — eliminates muddy wallpaper bleed-through
            // and harmonizes cleanly with adjacent Light/Dark chat windows.
            ChatDeckTheme.canvas(colorScheme)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                // Clean monochrome rail header aligned with adjacent app titlebars:
                // zero fake colored traffic lights, zero speaker-notch bar, razor-sharp on 1x & 2x displays.
                topControlHeader
                    .padding(.top, 12)
                    .padding(.bottom, 10)

                // Managed Apps Rail — uses plain VStack when apps fit so empty rail space remains natively draggable
                ViewThatFits(in: .vertical) {
                    appsListContent
                        .padding(.top, 2)
                        .padding(.bottom, 10)

                    ScrollView(.vertical, showsIndicators: false) {
                        appsListContent
                            .padding(.top, 2)
                            .padding(.bottom, 10)
                    }
                }

                Spacer(minLength: 10)

                // Sculpted Bottom Utility Pod — groups controls into one cohesive tactile capsule
                bottomUtilityPod
                    .padding(.bottom, 12)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(ChatDeckTheme.hairline(colorScheme))
                .frame(width: 0.5)
        }
    }

    // MARK: - Top Monochrome Rail Controls

    private var topControlHeader: some View {
        HStack(spacing: 4) {
            RailHeaderIconButton(
                systemName: orchestrator.isMaximized
                    ? "arrow.down.right.and.arrow.up.left"
                    : "arrow.up.left.and.arrow.down.right",
                helpText: orchestrator.isMaximized ? "还原窗口大小" : "铺满屏幕",
                isDestructiveHover: false
            ) {
                orchestrator.toggleMaximize()
            }

            RailHeaderIconButton(
                systemName: "xmark",
                helpText: "隐藏聊天工作台",
                isDestructiveHover: true
            ) {
                orchestrator.hideWorkspace()
            }
        }
        .frame(height: 22)
        .contextMenu {
            Button("隐藏聊天工作台") { orchestrator.hideWorkspace() }
            Button("最小化工作台") { orchestrator.minimizeWorkspace() }
            Button(orchestrator.isMaximized ? "还原窗口大小" : "铺满屏幕") {
                orchestrator.toggleMaximize()
            }
        }
    }

    // MARK: - App Dock Rail

    private var appsListContent: some View {
        VStack(spacing: 6) {
            ForEach(Array(store.apps.enumerated()), id: \.element.id) { index, app in
                SidebarAppTile(
                    app: app,
                    index: index,
                    isSelected: orchestrator.selectedAppID == app.id,
                    isRunning: orchestrator.runningBundleIDs.contains(app.bundleIdentifier),
                    badge: badgeMonitor.badge(for: app),
                    shortcutHint: shortcutHint(for: index),
                    onSelect: {
                        orchestrator.selectApp(app)
                    },
                    onRealign: {
                        if orchestrator.selectedAppID != app.id {
                            orchestrator.selectApp(app)
                        } else {
                            orchestrator.realignActiveApp()
                        }
                    },
                    onToggleDetach: {
                        orchestrator.toggleDetachApp(app)
                    },
                    onQuitApp: {
                        orchestrator.quitManagedApp(app)
                    },
                    onRemove: {
                        store.removeApp(app)
                    }
                )
                .onDrag {
                    draggedAppID = app.id
                    return NSItemProvider(object: app.id.uuidString as NSString)
                }
                .onDrop(
                    of: [UTType.text],
                    delegate: SidebarAppDropDelegate(
                        targetApp: app,
                        apps: $store.apps,
                        draggedAppID: $draggedAppID
                    )
                )
            }
        }
    }

    // MARK: - Bottom Sculpted Utility Pod

    private var bottomUtilityPod: some View {
        VStack(spacing: 2) {
            SidebarUtilityButton(
                systemName: "plus",
                helpText: "添加更多应用",
                emphasized: true
            ) {
                onOpenAppPicker()
            }

            SidebarUtilityButton(
                systemName: "arrow.2.circlepath",
                helpText: "重新对齐当前窗口",
                emphasized: false
            ) {
                orchestrator.realignActiveApp()
            }

            ChatDeckSidebarGearButton(
                updater: ChatDeckAppDelegate.updater,
                hasAccessibility: orchestrator.hasAccessibilityPermission,
                onOpenSettings: onOpenSettings
            )
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 4)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(ChatDeckTheme.card(colorScheme))
                .shadow(
                    color: colorScheme == .dark ? Color.black.opacity(0.28) : Color.black.opacity(0.05),
                    radius: 5,
                    y: 2
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(ChatDeckTheme.hairline(colorScheme), lineWidth: 0.5)
        )
    }

    private func shortcutHint(for index: Int) -> String? {
        guard index < 9 else { return nil }
        let mod = store.settings.switchModifier
        guard mod != .disabled else { return nil }
        return "\(mod.symbol)\(index + 1)"
    }
}

// MARK: - Monochrome Rail Header Icon Button

private struct RailHeaderIconButton: View {
    @Environment(\.colorScheme) private var colorScheme

    let systemName: String
    let helpText: String
    let isDestructiveHover: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 10, weight: .medium))
                .foregroundColor(iconColor)
                .frame(width: 22, height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(hoverBackground)
                )
        }
        .buttonStyle(.plain)
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.12)) {
                isHovered = inside
            }
        }
        .help(helpText)
    }

    private var iconColor: Color {
        if isHovered {
            return isDestructiveHover
                ? ChatDeckTheme.redText(colorScheme)
                : ChatDeckTheme.textPrimary(colorScheme)
        }
        return ChatDeckTheme.textTertiary(colorScheme)
    }

    private var hoverBackground: Color {
        guard isHovered else { return .clear }
        if isDestructiveHover {
            return ChatDeckTheme.redText(colorScheme).opacity(colorScheme == .dark ? 0.18 : 0.11)
        }
        return ChatDeckTheme.hoverFill(colorScheme)
    }
}

// MARK: - App Rail Tile

private struct SidebarAppTile: View {
    @Environment(\.colorScheme) private var colorScheme

    let app: ManagedApp
    let index: Int
    let isSelected: Bool
    let isRunning: Bool
    let badge: String?
    let shortcutHint: String?

    let onSelect: () -> Void
    let onRealign: () -> Void
    let onToggleDetach: () -> Void
    let onQuitApp: () -> Void
    let onRemove: () -> Void

    @State private var isHovered = false
    @State private var appIcon: NSImage = NSImage()

    private var accentGreen: Color {
        ChatDeckTheme.greenText(colorScheme)
    }

    var body: some View {
        ZStack(alignment: .leading) {
            // Left emerald active indicator capsule (brand-aligned with mac_tools, hidden when inactive)
            Capsule(style: .continuous)
                .fill(accentGreen)
                .frame(width: 3, height: 22)
                .offset(x: 2.5)
                .scaleEffect(y: isSelected ? 1.0 : 0.25)
                .opacity(isSelected ? 1.0 : 0.0)
                .animation(.spring(response: 0.24, dampingFraction: 0.76), value: isSelected)

            HStack {
                Spacer(minLength: 0)
                Button(action: onSelect) {
                    ZStack(alignment: .topTrailing) {
                        ZStack(alignment: .bottom) {
                            ZStack(alignment: .bottomTrailing) {
                                // Sculpted elevated tile when selected; borderless airy hover fill otherwise
                                RoundedRectangle(cornerRadius: 13, style: .continuous)
                                    .fill(tileFill)
                                    .overlay {
                                        if isSelected {
                                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                                .fill(
                                                    RadialGradient(
                                                        colors: [
                                                            accentGreen.opacity(colorScheme == .dark ? 0.12 : 0.065),
                                                            .clear
                                                        ],
                                                        center: .leading,
                                                        startRadius: 2,
                                                        endRadius: 34
                                                    )
                                                )
                                        }
                                    }
                                    .overlay {
                                        if isSelected {
                                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                                .strokeBorder(activeBorderGradient, lineWidth: 0.75)
                                        }
                                    }
                                    .shadow(
                                        color: isSelected
                                            ? Color.black.opacity(colorScheme == .dark ? 0.36 : 0.08)
                                            : .clear,
                                        radius: isSelected ? 6 : 0,
                                        y: isSelected ? 2 : 0
                                    )
                                    .frame(width: 46, height: 46)

                                Image(nsImage: appIcon)
                                    .resizable()
                                    .interpolation(.high)
                                    .frame(width: isSelected ? 34 : 32, height: isSelected ? 34 : 32)
                                    .shadow(
                                        color: .black.opacity(isSelected ? 0.14 : 0.08),
                                        radius: isSelected ? 3 : 1.5,
                                        y: 1
                                    )
                                    .opacity(isRunning || isSelected ? 1.0 : 0.48)
                                    .saturation(app.isInstalled ? (isRunning || isSelected ? 1.0 : 0.80) : 0.1)
                                    .scaleEffect(isHovered && !isSelected ? 1.07 : 1.0)
                                    .animation(.spring(response: 0.20, dampingFraction: 0.72), value: isHovered)
                                    .animation(.spring(response: 0.22, dampingFraction: 0.78), value: isSelected)
                                    .offset(y: isSelected ? 0 : -1.5)
                                    .frame(width: 46, height: 46)

                                if app.isDetached {
                                    Image(systemName: "arrow.up.forward.circle.fill")
                                        .font(.system(size: 12))
                                        .foregroundStyle(.white, ChatDeckTheme.amberText(colorScheme))
                                        .offset(x: 2, y: 2)
                                }
                            }

                            // Tightly anchored Dock-style running dot inside the tile's bottom edge
                            // (clear Gestalt grouping with its own icon, never floating between neighbors)
                            Circle()
                                .fill(isRunning && !isSelected ? ChatDeckTheme.textSecondary(colorScheme).opacity(0.58) : .clear)
                                .frame(width: 3.5, height: 3.5)
                                .padding(.bottom, 1.5)
                                .animation(.easeOut(duration: 0.16), value: isRunning)
                                .animation(.easeOut(duration: 0.16), value: isSelected)
                        }

                        // Unread badge with exact surface-matched cutout ring
                        if let badge, !badge.isEmpty {
                            Text(badge)
                                .font(.system(size: 9.5, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .foregroundColor(.white)
                                .padding(.horizontal, badge.count > 1 ? 5 : 4)
                                .frame(minWidth: 16, minHeight: 16)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(ChatDeckTheme.redText(colorScheme))
                                )
                                .overlay(
                                    Capsule(style: .continuous)
                                        .strokeBorder(
                                            isSelected ? ChatDeckTheme.activeTile(colorScheme) : ChatDeckTheme.canvas(colorScheme),
                                            lineWidth: 1.5
                                        )
                                )
                                .shadow(color: .black.opacity(0.16), radius: 2, y: 1)
                                .offset(x: 4, y: -3)
                        }
                    }
                }
                .buttonStyle(.plain)
                Spacer(minLength: 0)
            }
        }
        .frame(height: 48)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.13)) {
                isHovered = hovering
            }
        }
        .help(tooltipText)
        .onAppear {
            appIcon = app.loadIcon()
        }
        .onChange(of: isRunning) { _, _ in
            appIcon = app.loadIcon()
        }
        .contextMenu {
            Button("切换到 \(app.displayName)") { onSelect() }
            Button("重新对齐窗口") { onRealign() }
            Divider()
            Button(app.isDetached ? "恢复窗口整合" : "暂时独立显示（不吸附）") {
                onToggleDetach()
            }
            if isRunning {
                Button("退出 \(app.displayName)") { onQuitApp() }
            }
            Divider()
            Button("从侧边栏移除", role: .destructive) { onRemove() }
        }
    }

    private var tileFill: Color {
        if isSelected {
            return ChatDeckTheme.activeTile(colorScheme)
        }
        if isHovered {
            return ChatDeckTheme.hoverFill(colorScheme)
        }
        return .clear
    }

    private var activeBorderGradient: LinearGradient {
        if colorScheme == .dark {
            return LinearGradient(
                colors: [Color.white.opacity(0.20), Color.white.opacity(0.05)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        return LinearGradient(
            colors: [Color.black.opacity(0.07), Color.black.opacity(0.04)],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    private var tooltipText: String {
        var parts = [app.displayName]
        if let shortcutHint {
            parts.append("(\(shortcutHint))")
        }
        if let badge, !badge.isEmpty {
            parts.append("· \(badge) 条未读")
        } else if !isRunning {
            parts.append("· 未启动")
        }
        if app.isDetached {
            parts.append("· 已独立")
        }
        return parts.joined(separator: " ")
    }
}

// MARK: - Bottom Utility Buttons

private struct SidebarUtilityButton: View {
    @Environment(\.colorScheme) private var colorScheme

    let systemName: String
    let helpText: String
    let emphasized: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: emphasized ? 13.5 : 13, weight: emphasized ? .semibold : .medium))
                .foregroundColor(
                    isHovered
                        ? ChatDeckTheme.textPrimary(colorScheme)
                        : (emphasized ? ChatDeckTheme.textPrimary(colorScheme).opacity(0.84) : ChatDeckTheme.textSecondary(colorScheme))
                )
                .frame(width: 36, height: 32)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(isHovered ? ChatDeckTheme.hoverFill(colorScheme) : .clear)
                )
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
        .help(helpText)
    }
}

private struct SidebarAppDropDelegate: DropDelegate {
    let targetApp: ManagedApp
    @Binding var apps: [ManagedApp]
    @Binding var draggedAppID: UUID?

    func dropEntered(info: DropInfo) {
        guard let draggedID = draggedAppID,
              draggedID != targetApp.id,
              let fromIndex = apps.firstIndex(where: { $0.id == draggedID }),
              let toIndex = apps.firstIndex(where: { $0.id == targetApp.id }) else {
            return
        }
        withAnimation(.easeInOut(duration: 0.16)) {
            apps.move(fromOffsets: IndexSet(integer: fromIndex), toOffset: toIndex > fromIndex ? toIndex + 1 : toIndex)
        }
    }

    func performDrop(info: DropInfo) -> Bool {
        draggedAppID = nil
        return true
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }
}

private struct ChatDeckSidebarGearButton: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var updater: MacToolsUpdater
    let hasAccessibility: Bool
    let onOpenSettings: () -> Void

    var body: some View {
        let hasUpdate = updater.status.availableRelease != nil
        let dotColor: Color? = !hasAccessibility
            ? ChatDeckTheme.amberText(colorScheme)
            : (hasUpdate ? ChatDeckTheme.greenText(colorScheme) : nil)
        let tip: String = {
            if let rel = updater.status.availableRelease {
                return "偏好设置（发现新版本 \(rel.displayVersion)）"
            }
            return "偏好设置"
        }()

        ZStack(alignment: .topTrailing) {
            SidebarUtilityButton(
                systemName: "gearshape",
                helpText: tip,
                emphasized: false
            ) {
                onOpenSettings()
            }
            if let dotColor {
                Circle()
                    .fill(dotColor)
                    .frame(width: 6.5, height: 6.5)
                    .overlay(
                        Circle().strokeBorder(ChatDeckTheme.card(colorScheme), lineWidth: 1.2)
                    )
                    .offset(x: -6, y: 6)
            }
        }
    }
}
