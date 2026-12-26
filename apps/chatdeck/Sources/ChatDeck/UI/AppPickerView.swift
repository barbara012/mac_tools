import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class AppPickerWindowController: NSWindowController, NSWindowDelegate {
    init(store: SettingsStore, orchestrator: WindowOrchestrator) {
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 560),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        super.init(window: win)

        win.delegate = self
        win.title = "添加应用到 ChatDeck"
        win.isReleasedWhenClosed = false
        win.minSize = NSSize(width: 440, height: 420)
        win.center()

        let root = AppPickerView(
            store: store,
            orchestrator: orchestrator,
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
        WindowOrchestrator.shared.isAuxiliaryWindowOpen = true
        window?.center()
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        WindowOrchestrator.shared.isAuxiliaryWindowOpen = false
    }
}

private enum AppFilterTab: String, CaseIterable, Identifiable {
    case all = "全部应用"
    case chat = "常用通讯"
    case running = "正在运行"

    var id: String { rawValue }
}

struct AppPickerView: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var orchestrator: WindowOrchestrator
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
        VStack(spacing: 0) {
            // Header + Search
            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundColor(.secondary)
                    TextField("搜索已安装的 macOS 应用（如 飞书、钉钉、Slack、Discord…）", text: $searchText)
                        .textFieldStyle(.plain)
                    if !searchText.isEmpty {
                        Button {
                            searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundColor(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                )

                Picker("筛选", selection: $filterTab) {
                    ForEach(AppFilterTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            .padding(14)

            Divider()

            // List
            if isLoading {
                VStack(spacing: 10) {
                    ProgressView()
                    Text("正在扫描已安装应用…")
                        .font(.callout)
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if filteredApps.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "app.badge.checkmark")
                        .font(.system(size: 34))
                        .foregroundColor(.secondary)
                    Text("未找到匹配的应用")
                        .font(.headline)
                    Text("你可以尝试更换关键词，或点击左下角从访达手动选择 .app 文件。")
                        .font(.callout)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 300)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(filteredApps) { candidate in
                    let isAdded = store.apps.contains(where: { $0.bundleIdentifier == candidate.bundleIdentifier })
                    HStack(spacing: 12) {
                        Image(nsImage: AppIconCache.shared.icon(forPath: candidate.appURL.path, bundleID: candidate.bundleIdentifier))
                            .resizable()
                            .interpolation(.high)
                            .frame(width: 34, height: 34)

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(candidate.displayName)
                                    .font(.body.weight(.medium))
                                if candidate.isRunning {
                                    Text("运行中")
                                        .font(.caption2.weight(.medium))
                                        .foregroundColor(.green)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(Capsule().fill(Color.green.opacity(0.14)))
                                }
                            }
                            Text(candidate.bundleIdentifier)
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                        }

                        Spacer()

                        if isAdded {
                            Button("移除") {
                                if let existing = store.apps.first(where: { $0.bundleIdentifier == candidate.bundleIdentifier }) {
                                    store.removeApp(existing)
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        } else {
                            Button("添加") {
                                let added = store.addApp(
                                    bundleIdentifier: candidate.bundleIdentifier,
                                    displayName: candidate.displayName,
                                    appPath: candidate.appURL.path
                                )
                                if store.apps.count == 1 {
                                    orchestrator.selectApp(added)
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                    }
                    .padding(.vertical, 3)
                }
                .listStyle(.inset)
            }

            Divider()

            // Footer
            HStack {
                Button("从访达选择 .app…") {
                    chooseAppFromFinder()
                }
                .buttonStyle(.bordered)

                Spacer()

                Text("已添加 \(store.apps.count) 个应用")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .padding(.trailing, 8)

                Button("完成") {
                    onClose()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
            .padding(12)
        }
        .onAppear {
            loadApps()
        }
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
