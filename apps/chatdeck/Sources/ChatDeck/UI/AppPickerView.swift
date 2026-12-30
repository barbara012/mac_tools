import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class AppPickerRefreshModel: ObservableObject {
    @Published var revision: Int = 0
}

@MainActor
final class AppPickerWindowController: NSWindowController, NSWindowDelegate {
    private let refreshModel = AppPickerRefreshModel()

    init(store: SettingsStore, orchestrator: WindowOrchestrator) {
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 580),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        super.init(window: win)

        win.delegate = self
        win.title = "添加应用到 ChatDeck"
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.isMovableByWindowBackground = true
        win.isReleasedWhenClosed = false
        win.isRestorable = false
        win.backgroundColor = ChatDeckTheme.canvasNSColor
        win.minSize = NSSize(width: 460, height: 440)
        win.center()

        let root = AppPickerView(
            store: store,
            orchestrator: orchestrator,
            refreshModel: refreshModel,
            onClose: { [weak self] in
                self?.close()
            }
        )
        win.contentView = NSHostingView(rootView: root)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func present() {
        refreshModel.revision &+= 1
        window?.center()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

private enum AppFilterTab: String, CaseIterable, Identifiable {
    case all = "全部应用"
    case chat = "常用通讯"
    case running = "正在运行"

    var id: String { rawValue }
}

struct AppPickerView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var store: SettingsStore
    @ObservedObject var orchestrator: WindowOrchestrator
    @ObservedObject fileprivate var refreshModel: AppPickerRefreshModel
    let onClose: () -> Void

    @State private var discoveredApps: [DiscoveredApp] = []
    @State private var isLoading = true
    @State private var searchText = ""
    @State private var filterTab: AppFilterTab = .all

    private var filteredApps: [DiscoveredApp] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return discoveredApps.filter { app in
            switch filterTab {
            case .all: break
            case .chat:
                if !app.isPopularChat { return false }
            case .running:
                if !app.isRunning { return false }
            }
            if query.isEmpty { return true }
            return app.displayName.lowercased().contains(query)
                || app.bundleIdentifier.lowercased().contains(query)
        }
    }

    var body: some View {
        ZStack {
            ChatDeckTheme.canvas(colorScheme)
                .ignoresSafeArea()

            VStack(spacing: 12) {
                // Header + Search + Custom Pill Filter
                VStack(alignment: .leading, spacing: 10) {
                    Text("添加应用到工作台")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(ChatDeckTheme.textPrimary(colorScheme))

                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(ChatDeckTheme.textSecondary(colorScheme))
                        TextField("搜索已安装的 macOS 应用（如 飞书、钉钉、Slack、Discord…）", text: $searchText)
                            .textFieldStyle(.plain)
                            .font(.system(size: 13))
                        if !searchText.isEmpty {
                            Button {
                                searchText = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundColor(ChatDeckTheme.textTertiary(colorScheme))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(ChatDeckTheme.card(colorScheme))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(ChatDeckTheme.hairline(colorScheme), lineWidth: 0.5)
                    )

                    HStack(spacing: 4) {
                        ForEach(AppFilterTab.allCases) { tab in
                            let selected = filterTab == tab
                            Button {
                                withAnimation(.easeOut(duration: 0.14)) {
                                    filterTab = tab
                                }
                            } label: {
                                Text(tab.rawValue)
                                    .font(.system(size: 12, weight: selected ? .semibold : .medium))
                                    .foregroundColor(selected ? ChatDeckTheme.textPrimary(colorScheme) : ChatDeckTheme.textSecondary(colorScheme))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 6)
                                    .background(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .fill(selected ? ChatDeckTheme.card(colorScheme) : .clear)
                                            .shadow(
                                                color: selected && colorScheme == .light ? Color.black.opacity(0.05) : .clear,
                                                radius: 2,
                                                y: 1
                                            )
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(3)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(ChatDeckTheme.recessed(colorScheme))
                    )
                }
                .padding(.horizontal, 18)
                .padding(.top, 36)

                // Discovered Apps Card
                Group {
                    if isLoading {
                        VStack(spacing: 10) {
                            ProgressView()
                                .controlSize(.small)
                            Text("正在扫描已安装应用…")
                                .font(.system(size: 13))
                                .foregroundColor(ChatDeckTheme.textSecondary(colorScheme))
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if filteredApps.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "app.badge.checkmark")
                                .font(.system(size: 32))
                                .foregroundColor(ChatDeckTheme.textTertiary(colorScheme))
                            Text("未找到匹配的应用")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(ChatDeckTheme.textPrimary(colorScheme))
                            Text("可更换关键词，或点击左下角从访达手动选择 .app。")
                                .font(.system(size: 12.5))
                                .foregroundColor(ChatDeckTheme.textSecondary(colorScheme))
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: 280)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ScrollView(.vertical, showsIndicators: true) {
                            LazyVStack(spacing: 0) {
                                ForEach(Array(filteredApps.enumerated()), id: \.element.id) { idx, candidate in
                                    if idx > 0 {
                                        Rectangle()
                                            .fill(ChatDeckTheme.separator(colorScheme))
                                            .frame(height: 0.5)
                                            .padding(.leading, 58)
                                    }
                                    candidateRow(candidate)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
                .chatDeckCard()
                .padding(.horizontal, 18)

                // Footer Bar
                HStack(spacing: 10) {
                    Button {
                        chooseAppFromFinder()
                    } label: {
                        Text("从访达选择 .app…")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(ChatDeckTheme.textPrimary(colorScheme))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(Capsule().fill(ChatDeckTheme.recessed(colorScheme)))
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    Text("已添加 \(store.apps.count) 个")
                        .font(.system(size: 12))
                        .foregroundColor(ChatDeckTheme.textSecondary(colorScheme))

                    Button {
                        onClose()
                    } label: {
                        Text("完成")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 7)
                            .background(Capsule().fill(ChatDeckTheme.ctaGreenFill))
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.defaultAction)
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 16)
            }
        }
        .onAppear {
            loadApps()
        }
        .onChange(of: refreshModel.revision) { _, _ in
            loadApps()
        }
    }

    private func candidateRow(_ candidate: DiscoveredApp) -> some View {
        let isAdded = store.apps.contains(where: { $0.bundleIdentifier == candidate.bundleIdentifier })
        return HStack(spacing: 12) {
            Image(nsImage: AppIconCache.shared.icon(forPath: candidate.appURL.path, bundleID: candidate.bundleIdentifier))
                .resizable()
                .interpolation(.high)
                .frame(width: 32, height: 32)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(candidate.displayName)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(ChatDeckTheme.textPrimary(colorScheme))
                    if candidate.isRunning {
                        Text("运行中")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(ChatDeckTheme.greenText(colorScheme))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(
                                Capsule().fill(ChatDeckTheme.greenText(colorScheme).opacity(colorScheme == .dark ? 0.16 : 0.11))
                            )
                    }
                }
                Text(candidate.bundleIdentifier)
                    .font(.system(size: 11))
                    .foregroundColor(ChatDeckTheme.textTertiary(colorScheme))
                    .lineLimit(1)
            }

            Spacer()

            if isAdded {
                Button {
                    if let existing = store.apps.first(where: { $0.bundleIdentifier == candidate.bundleIdentifier }) {
                        store.removeApp(existing)
                    }
                } label: {
                    Text("移除")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(ChatDeckTheme.textSecondary(colorScheme))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(ChatDeckTheme.recessed(colorScheme)))
                }
                .buttonStyle(.plain)
            } else {
                Button {
                    let added = store.addApp(
                        bundleIdentifier: candidate.bundleIdentifier,
                        displayName: candidate.displayName,
                        appPath: candidate.appURL.path
                    )
                    if store.apps.count == 1 {
                        orchestrator.selectApp(added)
                    }
                } label: {
                    Text("添加")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(ChatDeckTheme.ctaGreenFill))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private func loadApps() {
        isLoading = true
        DispatchQueue.global(qos: .userInitiated).async {
            let scanned = AppScanner.scanInstalledApps()
            DispatchQueue.main.async {
                self.discoveredApps = scanned
                self.isLoading = false
            }
        }
    }

    private func chooseAppFromFinder() {
        let panel = NSOpenPanel()
        panel.title = "选择要整合的 macOS 应用"
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")

        if panel.runModal() == .OK {
            for url in panel.urls {
                guard let bundle = Bundle(url: url),
                      let bundleID = bundle.bundleIdentifier else { continue }
                let name = AppScanner.localizedDisplayName(for: url, bundle: bundle)
                _ = store.addApp(bundleIdentifier: bundleID, displayName: name, appPath: url.path)
            }
            loadApps()
        }
    }
}
