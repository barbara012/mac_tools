import AppKit
import SwiftUI

struct AppUninstallerView: View {
    @EnvironmentObject private var state: AppState

    enum AppSort: String, CaseIterable, Identifiable {
        case bySize = "按体积"
        case byName = "按名称"
        var id: String { rawValue }
    }

    @State private var searchText: String = ""
    @State private var sortMode: AppSort = .bySize
    @State private var showUninstallConfirm: Bool = false
    @State private var confirmResetOnly: Bool = false

    private var filteredApps: [InstalledAppItem] {
        let base = state.installedApps.filter { app in
            guard !searchText.isEmpty else { return true }
            let q = searchText.lowercased()
            let fileBase = app.url.deletingPathExtension().lastPathComponent.lowercased()
            return app.name.lowercased().contains(q)
                || app.bundleID.lowercased().contains(q)
                || fileBase.contains(q)
                || (app.isInputMethod && ("输入法".contains(q) || "ime".contains(q)))
        }
        switch sortMode {
        case .bySize:
            return base.sorted { $0.totalBytes > $1.totalBytes }
        case .byName:
            return base.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            topHeader

            HStack(spacing: 12) {
                appListPane
                    .frame(width: 238)
                    .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(ProDark.cardBg))
                    .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(ProDark.hairline, lineWidth: 0.5))

                artifactInspectorPane
                    .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
                    .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(ProDark.cardBg))
                    .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(ProDark.hairline, lineWidth: 0.5))
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 16)
        }
        .onAppear {
            state.scanInstalledAppsNow(force: false)
        }
        .alert(confirmResetOnly ? "确认重置「\(state.selectedApp?.name ?? "")」？" : "确认彻底卸载「\(state.selectedApp?.name ?? "")」？", isPresented: $showUninstallConfirm) {
            Button("取消", role: .cancel) {}
            Button(confirmResetOnly ? "确认重置" : "彻底卸载", role: .destructive) {
                state.uninstallSelectedApp(resetOnly: confirmResetOnly)
            }
        } message: {
            if let app = state.selectedApp {
                let targets = confirmResetOnly
                    ? app.artifacts.filter { $0.kind != .appBundle && $0.isSelected }
                    : app.selectedArtifacts
                let bytes = targets.reduce(0) { $0 + $1.sizeBytes }
                var lines: [String] = []
                if confirmResetOnly {
                    lines.append("将保留应用程序本体，仅清空 \(targets.count) 处缓存、偏好设置与支持数据（约 \(ByteFmt.string(bytes))）。")
                } else {
                    lines.append("将卸载应用本体并同步清理全盘 \(targets.count) 处关联文件（支持数据、偏好设置、沙盒与 Group 容器、后台 LaunchAgent 自启项），共约 \(ByteFmt.string(bytes))。")
                }
                if app.isInputMethod && !confirmResetOnly {
                    lines.append("检测到这是 macOS 第三方输入法，卸载前会自动从系统输入源停用、关闭内置扩展并退出后台进程（系统目录需要一次触控 ID 或密码授权）。")
                } else if app.isRunning {
                    lines.append("检测到该应用正在运行，操作前会自动安全退出该进程。")
                }
                lines.append("清理方式：\(state.deletionMode.rawValue)")
                return Text(lines.joined(separator: "\n\n"))
            }
            return Text("")
        }
    }

    // MARK: - Top Header

    private var topHeader: some View {
        HStack(spacing: 12) {
            Text("应用卸载")
                .font(.system(size: 22, weight: .bold, design: .rounded))
                .foregroundStyle(.white)

            Spacer()

            HStack(spacing: 3) {
                ForEach(AppSort.allCases) { s in
                    let active = (sortMode == s)
                    Button {
                        SoundCue.playTick()
                        sortMode = s
                    } label: {
                        Text(s.rawValue)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(active ? ProDark.textPrimary : ProDark.textSecondary)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 5.5)
                            .background(Capsule().fill(active ? ProDark.controlActive : Color.clear))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(2.5)
            .background(Capsule().fill(ProDark.controlFill))

            Button {
                SoundCue.playTick()
                state.scanInstalledAppsNow(force: true)
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(ProDark.textPrimary)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(ProDark.controlFill))
            }
            .buttonStyle(.plain)
            .disabled(state.isScanningApps || state.isCleaning)
        }
        .padding(.horizontal, 24)
        .padding(.top, 24)
        .padding(.bottom, 14)
    }

    // MARK: - Left App List Pane

    private var appListPane: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.55))
                TextField("搜索软件或 Bundle ID...", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.subheadline)
                    .foregroundStyle(.white)
                if !searchText.isEmpty {
                    Button { searchText = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.white.opacity(0.55))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(Capsule().fill(Color.white.opacity(0.09)))
            .padding(12)

            if state.isScanningApps && state.installedApps.isEmpty {
                VStack(spacing: 10) {
                    ProgressView().tint(.mint)
                    Text("正在扫描已安装软件...")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.70))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 5) {
                        ForEach(filteredApps) { app in
                            appRow(app)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.bottom, 12)
                }
            }
        }
    }

    private func appRow(_ app: InstalledAppItem) -> some View {
        let isSelected = (state.selectedAppID == app.id)
        return Button {
            SoundCue.playTick()
            state.selectInstalledApp(app.id)
        } label: {
            HStack(spacing: 10) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: app.appPath))
                    .resizable()
                    .frame(width: 34, height: 34)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(app.name)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        if app.isInputMethod {
                            Text("输入法")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(ProDark.reviewAmber)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(ProDark.reviewAmber.opacity(0.16)))
                                .fixedSize()
                        }
                        if app.isRunning {
                            Circle()
                                .fill(ProDark.safeGreen)
                                .frame(width: 6, height: 6)
                                .help("正在运行")
                        }
                    }
                    Text(app.version.isEmpty ? app.bundleID : "v\(app.version)")
                        .font(.caption2)
                        .foregroundStyle(ProDark.textTertiary)
                        .lineLimit(1)
                }

                Spacer()

                Text(ByteFmt.compactGB(app.totalBytes))
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(isSelected ? ProDark.textPrimary : ProDark.textSecondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isSelected ? ProDark.controlFill : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Right Artifact Inspector Pane

    @ViewBuilder
    private var artifactInspectorPane: some View {
        if let app = state.selectedApp {
            VStack(spacing: 0) {
                // Hero App Header (Responsive — zero right-edge clipping at narrow widths!)
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .center, spacing: 14) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: app.appPath))
                            .resizable()
                            .frame(width: 48, height: 48)
                            .fixedSize()

                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 7) {
                                Text(app.name)
                                    .font(.system(size: 18, weight: .bold, design: .rounded))
                                    .foregroundStyle(ProDark.textPrimary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.82)
                                if app.isInputMethod {
                                    Text("输入法")
                                        .font(.caption2.weight(.semibold))
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2.5)
                                        .background(Capsule().fill(ProDark.reviewAmber.opacity(0.16)))
                                        .foregroundStyle(ProDark.reviewAmber)
                                        .fixedSize()
                                }
                                if app.isRunning {
                                    Label("运行中", systemImage: "circle.fill")
                                        .font(.caption2.weight(.semibold))
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2.5)
                                        .background(Capsule().fill(ProDark.safeGreen.opacity(0.16)))
                                        .foregroundStyle(ProDark.safeGreen)
                                        .fixedSize()
                                }
                            }

                            HStack(spacing: 7) {
                                if !app.bundleID.isEmpty {
                                    Text(app.bundleID)
                                        .font(.system(.caption, design: .monospaced))
                                        .foregroundStyle(.white.opacity(0.58))
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                                if let team = app.teamID {
                                    Text("Team \(team)")
                                        .font(.caption2.weight(.medium))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1.5)
                                        .background(Capsule().fill(Color.white.opacity(0.10)))
                                        .foregroundStyle(.white.opacity(0.70))
                                        .lineLimit(1)
                                        .fixedSize()
                                }
                            }
                        }
                        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                    }

                    HStack(spacing: 10) {
                        Text("本体 \(ByteFmt.string(app.appSizeBytes))")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.white.opacity(0.68))
                            .lineLimit(1)
                        Text("· 关联 \(max(0, app.artifacts.count - 1)) 处（\(ByteFmt.string(app.associatedBytes))）")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(ProDark.reviewAmber)
                            .lineLimit(1)

                        Spacer(minLength: 6)

                        Button {
                            SoundCue.playTick()
                            state.setAppArtifactsSelection(appID: app.id, includeBundle: true, includeAssociated: true)
                        } label: {
                            Text("全选")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4.5)
                                .background(Capsule().fill(Color.white.opacity(0.13)))
                        }
                        .buttonStyle(.plain)
                        .fixedSize()
                        .help("全选应用本体及所有关联文件（彻底卸载）")

                        Button {
                            SoundCue.playTick()
                            state.setAppArtifactsSelection(appID: app.id, includeBundle: false, includeAssociated: true)
                        } label: {
                            Text("仅选数据")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.white.opacity(0.85))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4.5)
                                .background(Capsule().fill(Color.white.opacity(0.08)))
                        }
                        .buttonStyle(.plain)
                        .fixedSize()
                        .help("保留应用本体，仅勾选数据与缓存（重置软件）")
                    }
                    .monospacedDigit()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)

                Rectangle().fill(Color.white.opacity(0.09)).frame(height: 1)

                if app.isScanningArtifacts {
                    VStack(spacing: 12) {
                        ProgressView().controlSize(.large).tint(.mint)
                        Text("正在检索 16+ 处 macOS 系统目录中的关联文件...")
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.72))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView(showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 14) {
                            ForEach(AppArtifactKind.allCases) { kind in
                                let items = app.artifacts.filter { $0.kind == kind }
                                if !items.isEmpty {
                                    artifactGroupCard(appID: app.id, kind: kind, items: items)
                                }
                            }
                        }
                        .padding(16)
                    }
                }

                Rectangle().fill(Color.white.opacity(0.09)).frame(height: 1)

                // Bottom Uninstall & Reset Action Bar
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("已选 \(app.selectedArtifacts.count) / \(app.artifacts.count) 项 · 共 \(ByteFmt.string(app.selectedTotalBytes))")
                            .font(.system(size: 13, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .monospacedDigit()
                            .lineLimit(1)
                        Text("自动停用自启项 · \(state.deletionMode.shortLabel)")
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.58))
                            .lineLimit(1)
                    }
                    .frame(minWidth: 0, alignment: .leading)

                    Spacer(minLength: 4)

                    Button {
                        SoundCue.playTick()
                        confirmResetOnly = true
                        showUninstallConfirm = true
                    } label: {
                        Label("仅重置", systemImage: "arrow.counterclockwise")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(Capsule().fill(Color.white.opacity(0.12)))
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                    .opacity(app.artifacts.filter { $0.kind != .appBundle && $0.isSelected }.isEmpty || state.isCleaning ? 0.42 : 1.0)
                    .disabled(app.artifacts.filter { $0.kind != .appBundle && $0.isSelected }.isEmpty || state.isCleaning)

                    Button {
                        SoundCue.playTick()
                        confirmResetOnly = false
                        showUninstallConfirm = true
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "trash.slash.fill")
                            Text("彻底卸载")
                        }
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(ProDark.destructiveRed))
                        .opacity(app.selectedArtifacts.isEmpty || state.isCleaning ? 0.40 : 1.0)
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                    .disabled(app.selectedArtifacts.isEmpty || state.isCleaning)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
                .background(ProDark.dockBg)
            }
        } else {
            ContentUnavailableView(
                "选择左侧任意软件",
                systemImage: "square.stack.3d.up.slash",
                description: Text("CleanLens 会自动深度扫描该软件在全盘分散的缓存、偏好设置、沙盒容器与开机自启项。")
            )
        }
    }

    private func artifactGroupCard(appID: String, kind: AppArtifactKind, items: [AppArtifact]) -> some View {
        let groupBytes = items.reduce(0) { $0 + $1.sizeBytes }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: kind.icon)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(kind.color)
                Text(kind.rawValue)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                Text("\(items.count) 处")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.55))
                Spacer()
                Text(ByteFmt.string(groupBytes))
                    .font(.caption.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.80))
            }

            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { idx, art in
                    HStack(spacing: 10) {
                        CircularCheckButton(isChecked: art.isSelected, accent: kind.color) {
                            state.toggleArtifact(appID: appID, artifactID: art.id)
                        }

                        Image(nsImage: NSWorkspace.shared.icon(forFile: art.path))
                            .resizable()
                            .frame(width: 22, height: 22)

                        VStack(alignment: .leading, spacing: 1.5) {
                            Text(art.name)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            Text(art.path.replacingOccurrences(of: FileManager.default.homeDirectoryForCurrentUser.path, with: "~"))
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.50))
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }

                        Spacer()

                        Text(ByteFmt.string(art.sizeBytes))
                            .font(.system(size: 12, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.white.opacity(0.90))
                            .frame(minWidth: 66, alignment: .trailing)

                        Button {
                            state.revealInFinder(art.url)
                        } label: {
                            Image(systemName: "folder")
                                .font(.caption2)
                                .foregroundStyle(.white.opacity(0.72))
                                .frame(width: 24, height: 24)
                                .background(Circle().fill(Color.white.opacity(0.08)))
                        }
                        .buttonStyle(.plain)
                        .help("在访达中显示")
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)

                    if idx < items.count - 1 {
                        Rectangle()
                            .fill(Color.white.opacity(0.07))
                            .frame(height: 1)
                            .padding(.leading, 44)
                    }
                }
            }
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.05)))
        }
    }
}
