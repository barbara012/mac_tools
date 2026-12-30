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
            // Transparent surface so the underlying native Apple Dock Liquid Glass
            // (NSGlassEffectView on macOS 26+ / NSVisualEffectView on macOS 14-15) refracts cleanly.
            Color.clear
                .ignoresSafeArea()

            VStack(spacing: 0) {
                // Clean monochrome rail header aligned with adjacent app titlebars
                topControlHeader
                    .padding(.top, 11)
                    .padding(.bottom, 9)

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

                // Subtle macOS Dock-style horizontal divider separating apps from utility controls
                Capsule(style: .continuous)
                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.22 : 0.16))
                    .frame(width: 24, height: 1)
                    .padding(.bottom, 10)

                // Translucent Glass Bottom Utility Pod
                bottomUtilityPod
                    .padding(.bottom, 12)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
    }

    // MARK: - Top Monochrome Rail Controls

    private var topControlHeader: some View {
        HStack(spacing: 4) {
            RailHeaderIconButton(
                systemName: orchestrator.isMaximized
                    ? "arrow.down.right.and.arrow.up.left"
                    : "arrow.up.left.and.arrow.down.right",
                helpText: orchestrator.isMaximized ? "还原窗口大小" : "铺满屏幕",
                isDestructiveHover: false,
                isMaximized: orchestrator.isMaximized,
                onAction: { orchestrator.toggleMaximize() },
                onHide: { orchestrator.hideWorkspace() },
                onMinimize: { orchestrator.minimizeWorkspace() },
                onToggleMaximize: { orchestrator.toggleMaximize() }
            )
            .frame(width: 24, height: 24)

            RailHeaderIconButton(
                systemName: "xmark",
                helpText: "隐藏聊天工作台",
                isDestructiveHover: true,
                isMaximized: orchestrator.isMaximized,
                onAction: { orchestrator.hideWorkspace() },
                onHide: { orchestrator.hideWorkspace() },
                onMinimize: { orchestrator.minimizeWorkspace() },
                onToggleMaximize: { orchestrator.toggleMaximize() }
            )
            .frame(width: 24, height: 24)
        }
        .frame(height: 24)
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
                    isInstalled: orchestrator.installedBundleIDs.contains(app.bundleIdentifier),
                    isSystemProtected: orchestrator.axProtectedBundleIDs.contains(app.bundleIdentifier),
                    badge: badgeMonitor.badge(for: app),
                    shortcutHint: shortcutHint(for: index),
                    onSelect: {
                        draggedAppID = nil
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
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .fill(colorScheme == .dark ? Color.white.opacity(0.07) : Color.white.opacity(0.18))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: colorScheme == .dark
                            ? [Color.white.opacity(0.20), Color.white.opacity(0.04)]
                            : [Color.white.opacity(0.55), Color.white.opacity(0.12)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.5
                )
        )
    }

    private func shortcutHint(for index: Int) -> String? {
        guard index < 9 else { return nil }
        let mod = store.settings.switchModifier
        guard mod != .disabled else { return nil }
        return "\(mod.symbol)\(index + 1)"
    }
}

// MARK: - Monochrome Rail Header Icon Button (AppKit-Backed Non-Draggable Control)

/// Native AppKit view with `mouseDownCanMoveWindow = false` and `acceptsFirstMouse = true`
/// so clicks & hover work 100% reliably inside the top 32pt titlebar zone of a non-activating
/// movable-by-background `NSPanel` without being swallowed by macOS window-drag tracking.
private struct RailHeaderIconButton: NSViewRepresentable {
    @Environment(\.colorScheme) private var colorScheme

    let systemName: String
    let helpText: String
    let isDestructiveHover: Bool
    let isMaximized: Bool
    let onAction: () -> Void
    let onHide: () -> Void
    let onMinimize: () -> Void
    let onToggleMaximize: () -> Void

    func makeNSView(context: Context) -> RailHeaderButtonNSView {
        let view = RailHeaderButtonNSView()
        applyConfig(to: view)
        return view
    }

    func updateNSView(_ nsView: RailHeaderButtonNSView, context: Context) {
        applyConfig(to: nsView)
    }

    private func applyConfig(to view: RailHeaderButtonNSView) {
        view.configure(
            systemName: systemName,
            helpText: helpText,
            isDark: colorScheme == .dark,
            isDestructiveHover: isDestructiveHover,
            isMaximized: isMaximized,
            onAction: onAction,
            onHide: onHide,
            onMinimize: onMinimize,
            onToggleMaximize: onToggleMaximize
        )
    }
}

private final class RailHeaderButtonNSView: NSView {
    private let iconView = NSImageView()
    private var trackingArea: NSTrackingArea?
    private var isHovered = false
    private var isPressed = false

    private var currentSystemName = ""
    private var isDark = false
    private var isDestructiveHover = false
    private var isMaximized = false

    private var onAction: (() -> Void)?
    private var onHide: (() -> Void)?
    private var onMinimize: (() -> Void)?
    private var onToggleMaximize: (() -> Void)?

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, alphaValue > 0, bounds.contains(convert(point, from: superview)) else {
            return nil
        }
        return self
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.cornerCurve = .continuous

        iconView.imageScaling = .scaleNone
        iconView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconView)
        NSLayoutConstraint.activate([
            iconView.centerXAnchor.constraint(equalTo: centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(
        systemName: String,
        helpText: String,
        isDark: Bool,
        isDestructiveHover: Bool,
        isMaximized: Bool,
        onAction: @escaping () -> Void,
        onHide: @escaping () -> Void,
        onMinimize: @escaping () -> Void,
        onToggleMaximize: @escaping () -> Void
    ) {
        self.toolTip = helpText
        self.isDark = isDark
        self.isDestructiveHover = isDestructiveHover
        self.isMaximized = isMaximized
        self.onAction = onAction
        self.onHide = onHide
        self.onMinimize = onMinimize
        self.onToggleMaximize = onToggleMaximize

        if currentSystemName != systemName {
            currentSystemName = systemName
            let cfg = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .medium)
            let img = NSImage(systemSymbolName: systemName, accessibilityDescription: helpText)?
                .withSymbolConfiguration(cfg)
            img?.isTemplate = true
            iconView.image = img
        }
        refreshAppearance()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        refreshAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        isPressed = false
        refreshAppearance()
    }

    override func mouseDown(with event: NSEvent) {
        isPressed = true
        refreshAppearance()
    }

    override func mouseDragged(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let inside = bounds.contains(pt)
        if isPressed != inside {
            isPressed = inside
            refreshAppearance()
        }
    }

    override func mouseUp(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let shouldFire = isPressed && bounds.contains(pt)
        isPressed = false
        isHovered = bounds.contains(pt)
        refreshAppearance()
        if shouldFire {
            onAction?()
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        let hideItem = NSMenuItem(title: "隐藏聊天工作台", action: #selector(handleMenuHide), keyEquivalent: "")
        hideItem.target = self
        menu.addItem(hideItem)

        let minItem = NSMenuItem(title: "最小化工作台", action: #selector(handleMenuMinimize), keyEquivalent: "")
        minItem.target = self
        menu.addItem(minItem)

        let maxItem = NSMenuItem(
            title: isMaximized ? "还原窗口大小" : "铺满屏幕",
            action: #selector(handleMenuMaximize),
            keyEquivalent: ""
        )
        maxItem.target = self
        menu.addItem(maxItem)
        return menu
    }

    @objc private func handleMenuHide() { onHide?() }
    @objc private func handleMenuMinimize() { onMinimize?() }
    @objc private func handleMenuMaximize() { onToggleMaximize?() }

    private func refreshAppearance() {
        let redColor = isDark
            ? NSColor(red: 1.0, green: 0.271, blue: 0.227, alpha: 1.0)
            : NSColor(red: 0.843, green: 0.0, blue: 0.082, alpha: 1.0)
        let primaryText = isDark
            ? NSColor.white.withAlphaComponent(0.95)
            : NSColor.black.withAlphaComponent(0.88)
        let restingText = isDark
            ? NSColor.white.withAlphaComponent(0.56)
            : NSColor.black.withAlphaComponent(0.48)

        if isHovered || isPressed {
            iconView.contentTintColor = isDestructiveHover ? redColor : primaryText
            let bgColor: NSColor
            if isDestructiveHover {
                bgColor = redColor.withAlphaComponent(isPressed ? (isDark ? 0.30 : 0.22) : (isDark ? 0.20 : 0.14))
            } else {
                bgColor = isDark
                    ? NSColor.white.withAlphaComponent(isPressed ? 0.22 : 0.14)
                    : NSColor.white.withAlphaComponent(isPressed ? 0.62 : 0.44)
            }
            layer?.backgroundColor = bgColor.cgColor
        } else {
            iconView.contentTintColor = restingText
            layer?.backgroundColor = NSColor.clear.cgColor
        }
    }
}

// MARK: - App Rail Tile

private struct SidebarAppTile: View {
    @Environment(\.colorScheme) private var colorScheme

    let app: ManagedApp
    let index: Int
    let isSelected: Bool
    let isRunning: Bool
    let isInstalled: Bool
    let isSystemProtected: Bool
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
                                // Luminous translucent Dock glass lens when selected; soft liquid hover fill otherwise
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(tileFill)
                                    .overlay {
                                        if isSelected {
                                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                                .strokeBorder(activeBorderGradient, lineWidth: 0.75)
                                        }
                                    }
                                    .shadow(
                                        color: isSelected
                                            ? Color.black.opacity(colorScheme == .dark ? 0.26 : 0.08)
                                            : .clear,
                                        radius: isSelected ? 6 : 0,
                                        y: isSelected ? 2 : 0
                                    )
                                    .frame(width: 46, height: 46)

                                Image(nsImage: appIcon)
                                    .resizable()
                                    .interpolation(.high)
                                    .frame(width: isSelected ? 35 : 33, height: isSelected ? 35 : 33)
                                    .shadow(
                                        color: .black.opacity(isSelected ? 0.24 : 0.14),
                                        radius: isSelected ? 4.5 : 2.5,
                                        y: isSelected ? 2 : 1.5
                                    )
                                    .opacity(isRunning || isSelected ? 1.0 : 0.56)
                                    .saturation(isInstalled ? (isRunning || isSelected ? 1.0 : 0.85) : 0.15)
                                    .scaleEffect(isHovered && !isSelected ? 1.09 : 1.0)
                                    .animation(.spring(response: 0.20, dampingFraction: 0.70), value: isHovered)
                                    .animation(.spring(response: 0.22, dampingFraction: 0.76), value: isSelected)
                                    .offset(y: isSelected ? 0 : -1.5)
                                    .frame(width: 46, height: 46)

                                if app.isDetached {
                                    Image(systemName: "arrow.up.forward.circle.fill")
                                        .font(.system(size: 12))
                                        .foregroundStyle(.white, ChatDeckTheme.amberText(colorScheme))
                                        .offset(x: 2, y: 2)
                                }
                            }

                            // Tightly anchored macOS Dock-style running dot inside the tile's bottom edge
                            Circle()
                                .fill(isRunning && !isSelected
                                    ? (colorScheme == .dark ? Color.white.opacity(0.75) : Color.black.opacity(0.55))
                                    : .clear)
                                .frame(width: 4, height: 4)
                                .padding(.bottom, 1.5)
                                .animation(.easeOut(duration: 0.16), value: isRunning)
                                .animation(.easeOut(duration: 0.16), value: isSelected)
                        }

                        // Unread badge with subtle translucent glass-harmonized rim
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
                                            Color.white.opacity(colorScheme == .dark ? 0.24 : 0.82),
                                            lineWidth: 1.0
                                        )
                                )
                                .shadow(color: .black.opacity(0.22), radius: 2.5, y: 1)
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
            return colorScheme == .dark ? Color.white.opacity(0.16) : Color.white.opacity(0.34)
        }
        if isHovered {
            return colorScheme == .dark ? Color.white.opacity(0.10) : Color.white.opacity(0.20)
        }
        return .clear
    }

    private var activeBorderGradient: LinearGradient {
        if colorScheme == .dark {
            return LinearGradient(
                colors: [Color.white.opacity(0.32), Color.white.opacity(0.06)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        return LinearGradient(
            colors: [Color.white.opacity(0.88), Color.white.opacity(0.22)],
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
        } else if isSystemProtected {
            parts.append("· 系统保护（拖动/缩放本窗口即可同步带动侧边栏与全部应用）")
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
                        ? Color.primary
                        : Color.primary.opacity(emphasized ? 0.86 : 0.66)
                )
                .frame(width: 36, height: 32)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(isHovered
                            ? (colorScheme == .dark ? Color.white.opacity(0.14) : Color.white.opacity(0.50))
                            : .clear)
                )
                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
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
