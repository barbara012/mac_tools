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

    @State private var hoveringTrafficLights = false
    @State private var draggedAppID: UUID?

    var body: some View {
        ZStack {
            // Clean neutral frosted glass wash to prevent muddy wallpaper color bleed
            (colorScheme == .dark
                ? Color(white: 0.13).opacity(0.46)
                : Color.white.opacity(0.56))
                .ignoresSafeArea()

            VStack(spacing: 0) {
                // Top Traffic Lights — aligned horizontally with standard macOS window titlebars
                trafficLightsBar
                    .padding(.top, 16)
                    .padding(.bottom, 12)

                hairlineDivider

                // Managed Apps Rail — uses plain VStack when apps fit so empty rail space remains natively draggable
                ViewThatFits(in: .vertical) {
                    appsListContent
                        .padding(.vertical, 12)

                    ScrollView(.vertical, showsIndicators: false) {
                        appsListContent
                            .padding(.vertical, 12)
                    }
                }

                Spacer(minLength: 8)

                hairlineDivider

                // Bottom Utility Controls
                VStack(spacing: 6) {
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
                .padding(.top, 10)
                .padding(.bottom, 14)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.07))
                .frame(width: 0.5)
        }
    }

    private var hairlineDivider: some View {
        Capsule()
            .fill(colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.08))
            .frame(width: 26, height: 1)
    }

    private var appsListContent: some View {
        VStack(spacing: 8) {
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

    private var trafficLightsBar: some View {
        HStack(spacing: 6.5) {
            TrafficLightButton(
                kind: .close,
                isHovered: hoveringTrafficLights,
                helpText: "隐藏聊天工作台"
            ) {
                orchestrator.hideWorkspace()
            }

            TrafficLightButton(
                kind: .minimize,
                isHovered: hoveringTrafficLights,
                helpText: "最小化"
            ) {
                orchestrator.minimizeWorkspace()
            }

            TrafficLightButton(
                kind: .zoom(isMaximized: orchestrator.isMaximized),
                isHovered: hoveringTrafficLights,
                helpText: orchestrator.isMaximized ? "还原窗口大小" : "铺满屏幕"
            ) {
                orchestrator.toggleMaximize()
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.12)) {
                hoveringTrafficLights = inside
            }
        }
    }

    private func shortcutHint(for index: Int) -> String? {
        guard index < 9 else { return nil }
        let mod = store.settings.switchModifier
        guard mod != .disabled else { return nil }
        return "\(mod.symbol)\(index + 1)"
    }
}

private enum TrafficLightKind {
    case close
    case minimize
    case zoom(isMaximized: Bool)

    var fillColor: Color {
        switch self {
        case .close: return Color(red: 1.0, green: 0.373, blue: 0.341)       // #FF5F57
        case .minimize: return Color(red: 0.996, green: 0.737, blue: 0.180)  // #FEBC2E
        case .zoom: return Color(red: 0.157, green: 0.784, blue: 0.251)      // #28C840
        }
    }

    var strokeColor: Color {
        switch self {
        case .close: return Color(red: 0.87, green: 0.25, blue: 0.22)
        case .minimize: return Color(red: 0.85, green: 0.59, blue: 0.08)
        case .zoom: return Color(red: 0.10, green: 0.64, blue: 0.18)
        }
    }

    var glyphColor: Color {
        switch self {
        case .close: return Color(red: 0.35, green: 0.03, blue: 0.02).opacity(0.72)
        case .minimize: return Color(red: 0.42, green: 0.24, blue: 0.0).opacity(0.72)
        case .zoom: return Color(red: 0.01, green: 0.30, blue: 0.05).opacity(0.72)
        }
    }
}

/// Crisp vector-drawn macOS traffic light button (renders razor-sharp on both 2x Retina and 1x external monitors).
private struct TrafficLightButton: View {
    let kind: TrafficLightKind
    let isHovered: Bool
    let helpText: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            EmptyView()
        }
        .buttonStyle(TrafficLightButtonStyle(kind: kind, isHovered: isHovered))
        .help(helpText)
    }
}

private struct TrafficLightButtonStyle: ButtonStyle {
    let kind: TrafficLightKind
    let isHovered: Bool

    func makeBody(configuration: Configuration) -> some View {
        ZStack {
            Circle()
                .fill(kind.fillColor)
                .frame(width: 11.5, height: 11.5)
                .overlay(
                    Circle()
                        .strokeBorder(kind.strokeColor.opacity(0.55), lineWidth: 0.6)
                )
                .brightness(configuration.isPressed ? -0.12 : 0)

            if isHovered {
                TrafficLightGlyph(kind: kind)
                    .stroke(kind.glyphColor, style: StrokeStyle(lineWidth: 1.25, lineCap: .round, lineJoin: .round))
                    .frame(width: 5.5, height: 5.5)
            }
        }
        .frame(width: 12, height: 12)
        .contentShape(Circle())
    }
}

private struct TrafficLightGlyph: Shape {
    let kind: TrafficLightKind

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
                // Inward arrows / compact restore mark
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

    private var indicatorHeight: CGFloat {
        if isSelected { return 20 }
        if isHovered { return 10 }
        if isRunning { return 4.5 }
        return 0
    }

    private var indicatorColor: Color {
        if isSelected { return Color.accentColor }
        if isHovered { return Color.primary.opacity(0.30) }
        if isRunning { return Color.primary.opacity(0.24) }
        return .clear
    }

    var body: some View {
        ZStack(alignment: .leading) {
            // Unified single-axis left rail indicator (active pill / hover pill / subtle running dot)
            Capsule(style: .continuous)
                .fill(indicatorColor)
                .frame(width: 3, height: indicatorHeight)
                .offset(x: 2.5)
                .animation(.spring(response: 0.24, dampingFraction: 0.78), value: isSelected)
                .animation(.easeOut(duration: 0.14), value: isHovered)

            // Elevated icon plate centered in rail
            HStack {
                Spacer(minLength: 0)
                Button(action: onSelect) {
                    ZStack(alignment: .topTrailing) {
                        ZStack(alignment: .bottomTrailing) {
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .fill(tileBackground)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                                        .strokeBorder(tileBorder, lineWidth: 0.75)
                                )
                                .shadow(
                                    color: isSelected
                                        ? Color.black.opacity(colorScheme == .dark ? 0.30 : 0.09)
                                        : .clear,
                                    radius: isSelected ? 5 : 0,
                                    y: isSelected ? 2 : 0
                                )
                                .frame(width: 46, height: 46)

                            Image(nsImage: appIcon)
                                .resizable()
                                .interpolation(.high)
                                .frame(width: 34, height: 34)
                                .shadow(color: .black.opacity(0.10), radius: 2, y: 1)
                                .opacity(isRunning || isSelected ? 1.0 : 0.46)
                                .saturation(app.isInstalled ? 1.0 : 0.1)
                                .scaleEffect(isHovered && !isSelected ? 1.05 : 1.0)
                                .animation(.spring(response: 0.20, dampingFraction: 0.72), value: isHovered)
                                .frame(width: 46, height: 46)

                            if app.isDetached {
                                Image(systemName: "arrow.up.forward.circle.fill")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.white, .orange)
                                    .offset(x: 2, y: 2)
                            }
                        }

                        // Dock unread badge with crisp surface ring cutout
                        if let badge, !badge.isEmpty {
                            Text(badge)
                                .font(.system(size: 9.5, weight: .bold, design: .rounded))
                                .foregroundColor(.white)
                                .padding(.horizontal, badge.count > 1 ? 5 : 4)
                                .frame(minWidth: 16, minHeight: 16)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(Color(red: 1.0, green: 0.231, blue: 0.188))
                                )
                                .overlay(
                                    Capsule(style: .continuous)
                                        .strokeBorder(
                                            colorScheme == .dark ? Color(white: 0.16) : Color.white.opacity(0.92),
                                            lineWidth: 1.5
                                        )
                                )
                                .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
                                .offset(x: 4, y: -2)
                        }
                    }
                }
                .buttonStyle(.plain)
                Spacer(minLength: 0)
            }
        }
        .frame(height: 48)
        .onHover { hovering in
            isHovered = hovering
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

    private var tileBackground: Color {
        if isSelected {
            return colorScheme == .dark
                ? Color.white.opacity(0.15)
                : Color.white.opacity(0.88)
        }
        if isHovered {
            return colorScheme == .dark
                ? Color.white.opacity(0.08)
                : Color.black.opacity(0.05)
        }
        return .clear
    }

    private var tileBorder: Color {
        if isSelected {
            return colorScheme == .dark
                ? Color.white.opacity(0.18)
                : Color.black.opacity(0.07)
        }
        return .clear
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
                .font(.system(size: emphasized ? 14 : 13.5, weight: emphasized ? .semibold : .medium))
                .foregroundColor(
                    isHovered
                        ? .primary
                        : (emphasized ? .primary.opacity(0.78) : .secondary)
                )
                .frame(width: 34, height: 32)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(buttonFill)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(
                            emphasized
                                ? (colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.06))
                                : .clear,
                            lineWidth: 0.6
                        )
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

    private var buttonFill: Color {
        if isHovered {
            return colorScheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.07)
        }
        if emphasized {
            return colorScheme == .dark ? Color.white.opacity(0.07) : Color.white.opacity(0.65)
        }
        return .clear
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
        let dotColor: Color? = !hasAccessibility ? .orange : (hasUpdate ? Color(red: 0.188, green: 0.820, blue: 0.345) : nil)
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
                    .frame(width: 7, height: 7)
                    .overlay(
                        Circle().strokeBorder(
                            colorScheme == .dark ? Color.black.opacity(0.6) : Color.white,
                            lineWidth: 1
                        )
                    )
                    .offset(x: -5, y: 5)
            }
        }
    }
}
