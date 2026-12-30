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

    @State private var hoveringWindowControls = false
    @State private var draggedAppID: UUID?

    var body: some View {
        ZStack {
            // Solid opaque mac_tools canvas — eliminates muddy wallpaper bleed-through
            // and harmonizes cleanly with adjacent Light/Dark chat windows.
            ChatDeckTheme.canvas(colorScheme)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                // Top Drag Handle + Stealth Window Controls
                // Quiet monochrome micro-dots at rest so they never clash with the chat app's traffic lights;
                // smoothly bloom into semantic macOS controls on hover.
                topControlHeader
                    .padding(.top, 10)
                    .padding(.bottom, 10)

                // Managed Apps Rail — uses plain VStack when apps fit so empty rail space remains natively draggable
                ViewThatFits(in: .vertical) {
                    appsListContent
                        .padding(.top, 4)
                        .padding(.bottom, 10)

                    ScrollView(.vertical, showsIndicators: false) {
                        appsListContent
                            .padding(.top, 4)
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

    // MARK: - Top Header (Drag Handle + Stealth Controls)

    private var topControlHeader: some View {
        VStack(spacing: 8) {
            // Subtle centered grip pill hinting that the rail is draggable
            Capsule(style: .continuous)
                .fill(ChatDeckTheme.textTertiary(colorScheme).opacity(hoveringWindowControls ? 0.65 : 0.42))
                .frame(width: 18, height: 2.5)

            HStack(spacing: hoveringWindowControls ? 6 : 7.5) {
                StealthWindowControlButton(
                    kind: .close,
                    isHovered: hoveringWindowControls,
                    helpText: "隐藏聊天工作台"
                ) {
                    orchestrator.hideWorkspace()
                }

                StealthWindowControlButton(
                    kind: .minimize,
                    isHovered: hoveringWindowControls,
                    helpText: "最小化"
                ) {
                    orchestrator.minimizeWorkspace()
                }

                StealthWindowControlButton(
                    kind: .zoom(isMaximized: orchestrator.isMaximized),
                    isHovered: hoveringWindowControls,
                    helpText: orchestrator.isMaximized ? "还原窗口大小" : "铺满屏幕"
                ) {
                    orchestrator.toggleMaximize()
                }
            }
            .frame(height: 14)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .onHover { inside in
            withAnimation(.spring(response: 0.22, dampingFraction: 0.78)) {
                hoveringWindowControls = inside
            }
        }
    }

    // MARK: - App Dock Rail

    private var appsListContent: some View {
        VStack(spacing: 5) {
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

// MARK: - Stealth Window Control Cluster

private enum WindowControlKind {
    case close
    case minimize
    case zoom(isMaximized: Bool)

    var activeFill: Color {
        switch self {
        case .close: return Color(red: 0.965, green: 0.365, blue: 0.337)       // refined coral
        case .minimize: return Color(red: 0.976, green: 0.722, blue: 0.196)    // refined amber
        case .zoom: return Color(red: 0.165, green: 0.753, blue: 0.298)        // refined emerald
        }
    }

    var activeStroke: Color {
        switch self {
        case .close: return Color(red: 0.82, green: 0.24, blue: 0.21)
        case .minimize: return Color(red: 0.82, green: 0.56, blue: 0.08)
        case .zoom: return Color(red: 0.09, green: 0.58, blue: 0.19)
        }
    }

    var glyphColor: Color {
        switch self {
        case .close: return Color(red: 0.34, green: 0.03, blue: 0.02).opacity(0.78)
        case .minimize: return Color(red: 0.42, green: 0.23, blue: 0.0).opacity(0.78)
        case .zoom: return Color(red: 0.01, green: 0.28, blue: 0.05).opacity(0.78)
        }
    }
}

private struct StealthWindowControlButton: View {
    @Environment(\.colorScheme) private var colorScheme
    let kind: WindowControlKind
    let isHovered: Bool
    let helpText: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            EmptyView()
        }
        .buttonStyle(StealthWindowControlStyle(kind: kind, isHovered: isHovered, colorScheme: colorScheme))
        .help(helpText)
    }
}

private struct StealthWindowControlStyle: ButtonStyle {
    let kind: WindowControlKind
    let isHovered: Bool
    let colorScheme: ColorScheme

    func makeBody(configuration: Configuration) -> some View {
        let diameter: CGFloat = isHovered ? 11.0 : 6.5
        ZStack {
            Circle()
                .fill(isHovered ? kind.activeFill : ChatDeckTheme.textTertiary(colorScheme).opacity(0.55))
                .frame(width: diameter, height: diameter)
                .overlay(
                    Circle()
                        .strokeBorder(
                            isHovered ? kind.activeStroke.opacity(0.45) : .clear,
                            lineWidth: 0.5
                        )
                )
                .brightness(configuration.isPressed ? -0.14 : 0)

            if isHovered {
                WindowControlGlyph(kind: kind)
                    .stroke(kind.glyphColor, style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
                    .frame(width: 5.2, height: 5.2)
                    .transition(.opacity.combined(with: .scale(scale: 0.6)))
            }
        }
        .frame(width: 12, height: 12)
        .contentShape(Circle())
    }
}

private struct WindowControlGlyph: Shape {
    let kind: WindowControlKind

    func path(in rect: CGRect) -> Path {
        var p = Path()
        switch kind {
        case .close:
            p.move(to: CGPoint(x: rect.minX + 0.4, y: rect.minY + 0.4))
            p.addLine(to: CGPoint(x: rect.maxX - 0.4, y: rect.maxY - 0.4))
            p.move(to: CGPoint(x: rect.maxX - 0.4, y: rect.minY + 0.4))
            p.addLine(to: CGPoint(x: rect.minX + 0.4, y: rect.maxY - 0.4))
        case .minimize:
            p.move(to: CGPoint(x: rect.minX, y: rect.midY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        case .zoom(let isMaximized):
            if isMaximized {
                p.move(to: CGPoint(x: rect.minX + 0.5, y: rect.midY))
                p.addLine(to: CGPoint(x: rect.maxX - 0.5, y: rect.midY))
            } else {
                p.move(to: CGPoint(x: rect.minX, y: rect.midY))
                p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
                p.move(to: CGPoint(x: rect.midX, y: rect.minY))
                p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
            }
        }
        return p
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
                .offset(x: 2.5, y: -3)
                .scaleEffect(y: isSelected ? 1.0 : 0.25)
                .opacity(isSelected ? 1.0 : 0.0)
                .animation(.spring(response: 0.24, dampingFraction: 0.76), value: isSelected)

            VStack(spacing: 3) {
                HStack {
                    Spacer(minLength: 0)
                    Button(action: onSelect) {
                        ZStack(alignment: .topTrailing) {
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
                                    .frame(width: 46, height: 46)

                                if app.isDetached {
                                    Image(systemName: "arrow.up.forward.circle.fill")
                                        .font(.system(size: 12))
                                        .foregroundStyle(.white, ChatDeckTheme.amberText(colorScheme))
                                        .offset(x: 2, y: 2)
                                }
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

                // Native macOS Dock-style centered running dot (hidden when active to keep visual focus clean)
                Circle()
                    .fill(isRunning && !isSelected ? ChatDeckTheme.textSecondary(colorScheme).opacity(0.55) : .clear)
                    .frame(width: 3.5, height: 3.5)
                    .animation(.easeOut(duration: 0.16), value: isRunning)
                    .animation(.easeOut(duration: 0.16), value: isSelected)
            }
        }
        .frame(height: 54)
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
