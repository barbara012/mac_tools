import AVKit
import AppKit
import Quartz
import SwiftUI

// MARK: - Native macOS QuickLook Coordinator (Preview PDFs, Office Docs, Archives, Images!)

@MainActor
final class QuickLookCoordinator: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    static let shared = QuickLookCoordinator()
    private var previewURL: URL?

    func preview(_ url: URL) {
        previewURL = url
        guard let panel = QLPreviewPanel.shared() else { return }
        panel.dataSource = self
        panel.delegate = self
        if panel.isVisible {
            panel.reloadData()
        } else {
            panel.makeKeyAndOrderFront(nil)
            panel.reloadData()
        }
    }

    nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        MainActor.assumeIsolated { previewURL == nil ? 0 : 1 }
    }

    nonisolated func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        MainActor.assumeIsolated { previewURL as NSURL? }
    }
}

// MARK: - WeChat Space View

struct WeChatSpaceView: View {
    @EnvironmentObject private var state: AppState

    @State private var subTab: WeChatSubTab = .overview
    @State private var searchText: String = ""
    @State private var sortOrder: WeChatSortOrder = .sizeDesc
    @State private var ageFilter: WeChatAgeFilter = .all
    @State private var fileSubFilter: WeChatFileSubFilter = .all

    @State private var previewingVideo: WeChatMediaItem?
    @State private var previewingImage: WeChatMediaItem?
    @State private var showGuidePopover = false
    @State private var showCleanMediaConfirm = false
    @State private var showCleanCacheConfirm = false

    private let jadeAccent = ProDark.safeGreen

    // MARK: - Filtered Collections

    private var filteredVideos: [WeChatMediaItem] {
        applyMediaFilters(state.wechatVideos)
    }

    private var filteredFiles: [WeChatMediaItem] {
        let base = applyMediaFilters(state.wechatFiles)
        if fileSubFilter == .all { return base }
        return base.filter { $0.fileSubFilter == fileSubFilter }
    }

    private var filteredImages: [WeChatMediaItem] {
        applyMediaFilters(state.wechatImages)
    }

    private var filteredDuplicateGroups: [WeChatDuplicateGroup] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return state.wechatReport.duplicateGroups.filter { group in
            let existingIDs = group.itemIDs.filter { state.weChatMediaItem(byID: $0) != nil }
            guard existingIDs.count >= 2 else { return false }
            if let acc = state.selectedWeChatAccountID {
                let anyInAcc = existingIDs.contains { state.weChatMediaItem(byID: $0)?.accountID == acc }
                if !anyInAcc { return false }
            }
            if !q.isEmpty && !group.representativeName.lowercased().contains(q) {
                return false
            }
            return true
        }
    }

    private func applyMediaFilters(_ items: [WeChatMediaItem]) -> [WeChatMediaItem] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let cutoff = ageFilter.cutoffDate
        let accFilter = state.selectedWeChatAccountID

        let filtered = items.filter { item in
            if let acc = accFilter, item.accountID != acc { return false }
            if let c = cutoff, item.modifiedDate > c { return false }
            if !q.isEmpty {
                let inName = item.name.lowercased().contains(q)
                let inMonth = item.monthKey.contains(q)
                let inExt = item.fileExtension.contains(q)
                if !inName && !inMonth && !inExt { return false }
            }
            return true
        }

        switch sortOrder {
        case .sizeDesc:
            return filtered.sorted { $0.sizeBytes > $1.sizeBytes }
        case .newest:
            return filtered.sorted { $0.modifiedDate > $1.modifiedDate }
        case .oldest:
            return filtered.sorted { $0.modifiedDate < $1.modifiedDate }
        }
    }

    // MARK: - Body

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                headerBar

                switch state.wechatAccessState {
                case .idle, .scanning:
                    scanningView
                case .permissionDenied(let path):
                    permissionDeniedView(path: path)
                case .notInstalled:
                    notInstalledView
                case .ready:
                    readyContent
                }
            }

            if let video = previewingVideo {
                WeChatVideoPreviewOverlay(
                    item: video,
                    isSelected: state.weChatMediaItem(byID: video.id)?.isSelected ?? video.isSelected,
                    onToggleSelect: {
                        SoundCue.playTick()
                        state.toggleWeChatMediaSelection(id: video.id, kind: .video)
                    },
                    onReveal: { state.revealInFinder(video.url) },
                    onDismiss: { previewingVideo = nil }
                )
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
                .zIndex(50)
            }

            if let img = previewingImage {
                WeChatImageLightboxOverlay(
                    item: img,
                    isSelected: state.weChatMediaItem(byID: img.id)?.isSelected ?? img.isSelected,
                    onToggleSelect: {
                        SoundCue.playTick()
                        state.toggleWeChatMediaSelection(id: img.id, kind: .image)
                    },
                    onReveal: { state.revealInFinder(img.url) },
                    onDismiss: { previewingImage = nil }
                )
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
                .zIndex(50)
            }
        }
        .animation(.spring(response: 0.25, dampingFraction: 0.86), value: previewingVideo?.id)
        .animation(.spring(response: 0.25, dampingFraction: 0.86), value: previewingImage?.id)
        .onAppear {
            if state.wechatAccessState == .idle {
                state.scanWeChatStorage()
            }
        }
        .alert("确认清理选中的微信媒体与文件？", isPresented: $showCleanMediaConfirm) {
            Button("取消", role: .cancel) {}
            Button(state.deletionMode.shortLabel, role: .destructive) {
                state.cleanSelectedWeChatMedia()
            }
        } message: {
            Text("将处理 \(state.selectedWeChatMediaItems.count) 个文件（预计 \(ByteFmt.string(state.selectedWeChatMediaBytes))），方式：\(state.deletionMode.rawValue)。\n微信加密数据库受底层锁死保护，不会被触碰。")
        }
        .alert("确认清理选中的微信安全缓存？", isPresented: $showCleanCacheConfirm) {
            Button("取消", role: .cancel) {}
            Button(state.deletionMode.shortLabel, role: .destructive) {
                state.cleanSelectedWeChatCaches()
            }
        } message: {
            Text("将清理 \(state.selectedWeChatCacheItems.count) 处缓存目录（预计 \(ByteFmt.string(state.selectedWeChatCacheBytes))），不会删除任何聊天文字与好友数据。")
        }
    }

    // MARK: - Top Header

    private var headerBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 10) {
                    Text("微信空间")
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)

                    if let ver = state.wechatReport.wechatVersion {
                        Text("WeChat \(ver)")
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundStyle(jadeAccent)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(jadeAccent.opacity(0.16)))
                    }

                    if state.wechatAccessState == .ready && state.wechatTotalBytes > 0 {
                        Text("共 \(ByteFmt.string(state.wechatTotalBytes))")
                            .font(.system(size: 12, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.white.opacity(0.76))
                    }
                }
            }

            Spacer()

            if state.wechatAccessState == .ready && state.wechatReport.accounts.count > 1 {
                Menu {
                    Button {
                        state.selectedWeChatAccountID = nil
                    } label: {
                        HStack {
                            Text("全部账号")
                            if state.selectedWeChatAccountID == nil { Image(systemName: "checkmark") }
                        }
                    }
                    Divider()
                    ForEach(state.wechatReport.accounts) { acc in
                        Button {
                            state.selectedWeChatAccountID = acc.id
                        } label: {
                            HStack {
                                Text("\(acc.displayName) (\(ByteFmt.compactGB(acc.totalBytes)))")
                                if state.selectedWeChatAccountID == acc.id { Image(systemName: "checkmark") }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "person.crop.circle")
                            .font(.caption)
                        Text(selectedAccountLabel)
                            .font(.caption.weight(.semibold))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .bold))
                    }
                    .foregroundStyle(.white.opacity(0.88))
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Color.white.opacity(0.10)))
                }
                .menuStyle(.borderlessButton)
            }

            Button {
                SoundCue.playTick()
                showGuidePopover.toggle()
            } label: {
                Label("按人清理指引", systemImage: "person.2.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.88))
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Color.white.opacity(0.10)))
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showGuidePopover, arrowEdge: .bottom) {
                weChatOfficialGuidePopover
            }

            Button {
                SoundCue.playTick()
                state.pickCustomWeChatFolder()
            } label: {
                Image(systemName: "folder.badge.plus")
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Color.white.opacity(0.10)))
            }
            .buttonStyle(.plain)
            .help("手动指定微信数据目录（xwechat_files 或容器目录）")

            Button {
                SoundCue.playTick()
                state.scanWeChatStorage(force: true)
            } label: {
                Image(systemName: "arrow.clockwise")
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Color.white.opacity(0.10)))
            }
            .buttonStyle(.plain)
            .disabled(state.wechatAccessState == .scanning)
            .help("重新扫描微信空间")
        }
        .padding(.horizontal, 24)
        .padding(.top, 24)
        .padding(.bottom, 12)
    }

    private var selectedAccountLabel: String {
        guard let id = state.selectedWeChatAccountID,
              let acc = state.wechatReport.accounts.first(where: { $0.id == id }) else {
            return "全部账号"
        }
        return acc.displayName
    }

    private var weChatOfficialGuidePopover: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "lock.shield.fill")
                    .foregroundStyle(jadeAccent)
                    .font(.title3)
                Text("如何按「具体联系人 / 群聊」精准清理？")
                    .font(.system(size: 14, weight: .bold, design: .rounded))
            }

            Text("微信 4.x 将好友名称与聊天记录存在 SQLCipher 4 加密库中。按人/群删除整段记录时，请使用微信内置入口，既能看清头像与名字，又能同步维护数据库索引：")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 7) {
                guideStepRow("1", "打开 Mac 微信，点击左下角「≡ 菜单 → 设置」")
                guideStepRow("2", "进入「账号与存储」（或 通用）→ 点击「存储空间」")
                guideStepRow("3", "点击「管理」，按占用从大到小勾选要清的人/群，顺手清理「历史版本冗余数据」")
            }

            HStack {
                Spacer()
                Button {
                    showGuidePopover = false
                    state.openWeChatApp()
                } label: {
                    Label("打开微信客户端", systemImage: "arrow.up.forward.app.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(jadeAccent))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(18)
        .frame(width: 360)
    }

    private func guideStepRow(_ num: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(num)
                .font(.system(size: 10.5, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .frame(width: 18, height: 18)
                .background(Circle().fill(jadeAccent.opacity(0.85)))
            Text(text)
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Access States

    private var scanningView: some View {
        VStack(spacing: 14) {
            ProgressView()
                .controlSize(.large)
                .tint(jadeAccent)
            Text(state.wechatScanStatus.isEmpty ? "正在高速扫描微信本地存储..." : state.wechatScanStatus)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.white.opacity(0.82))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func permissionDeniedView(path: String) -> some View {
        VStack(spacing: 20) {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [jadeAccent, Color(red: 0.08, green: 0.66, blue: 0.88)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 68, height: 68)
                    .shadow(color: jadeAccent.opacity(0.45), radius: 16, y: 6)
                Image(systemName: "folder.badge.gearshape")
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(.white)
            }

            VStack(spacing: 8) {
                Text("需要授权读取微信本地目录")
                    .font(.system(size: 19, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)

                Text("macOS 系统默认保护其他应用的容器目录。授权后 CleanLens 仅做本地只读扫描，预览明文视频/文件/缓存，绝不解密或触碰聊天数据库。")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.70))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 460)

                Text(path.replacingOccurrences(of: FileManager.default.homeDirectoryForCurrentUser.path, with: "~"))
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.45))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.top, 2)
            }

            HStack(spacing: 12) {
                Button {
                    SoundCue.playTick()
                    state.openFullDiskAccessSettings()
                } label: {
                    Label("开启完全磁盘访问权限", systemImage: "lock.open.fill")
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 10)
                        .background(
                            Capsule().fill(
                                LinearGradient(
                                    colors: [jadeAccent, Color(red: 0.08, green: 0.68, blue: 0.78)],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                        )
                        .shadow(color: jadeAccent.opacity(0.38), radius: 10, y: 4)
                }
                .buttonStyle(.plain)

                Button {
                    SoundCue.playTick()
                    state.pickCustomWeChatFolder()
                } label: {
                    Label("手动选择微信目录", systemImage: "folder")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Capsule().fill(Color.white.opacity(0.12)))
                }
                .buttonStyle(.plain)

                Button {
                    SoundCue.playTick()
                    state.scanWeChatStorage(force: true)
                } label: {
                    Label("已授权，重新扫描", systemImage: "arrow.clockwise")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.85))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Capsule().fill(Color.white.opacity(0.08)))
                }
                .buttonStyle(.plain)
            }

            Text("提示：开启「完全磁盘访问权限」后，如果系统提示重启 CleanLens，重新打开即可自动读取。")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.48))
        }
        .padding(34)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Color.black.opacity(0.22))
        )
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var notInstalledView: some View {
        VStack(spacing: 16) {
            Image(systemName: "message.badge.waveform")
                .font(.system(size: 42))
                .foregroundStyle(.white.opacity(0.42))
            Text("未在默认位置找到微信数据目录")
                .font(.headline)
                .foregroundStyle(.white)
            Text("如果你的微信数据迁移到了外置硬盘或其他自定义目录，可以手动选择目录扫描。")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.60))
            Button {
                state.pickCustomWeChatFolder()
            } label: {
                Label("选择微信数据目录", systemImage: "folder")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 9)
                    .background(Capsule().fill(jadeAccent))
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Ready Content

    private var readyContent: some View {
        VStack(spacing: 0) {
            // Sub-Tab Segmented Bar (Horizontally scrollable on narrow windows — zero clipping!)
            HStack(spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(WeChatSubTab.allCases) { tab in
                            let active = (subTab == tab)
                            Button {
                                SoundCue.playTick()
                                withAnimation(.spring(response: 0.25, dampingFraction: 0.82)) {
                                    subTab = tab
                                }
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: tab.icon)
                                        .font(.system(size: 11, weight: .semibold))
                                    Text(tab.rawValue)
                                        .font(.system(size: 12, weight: active ? .bold : .medium))
                                    if let count = subTabCount(tab), count > 0 {
                                        Text("\(count)")
                                            .font(.system(size: 10, weight: .bold, design: .rounded))
                                            .monospacedDigit()
                                            .padding(.horizontal, 5.5)
                                            .padding(.vertical, 1.5)
                                            .background(Capsule().fill(active ? Color.white.opacity(0.24) : Color.white.opacity(0.09)))
                                    }
                                }
                                .foregroundStyle(active ? ProDark.textPrimary : ProDark.textSecondary)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .background(
                                    Capsule().fill(active ? ProDark.controlActive : Color.white.opacity(0.045))
                                )
                            }
                            .buttonStyle(.plain)
                            .fixedSize()
                        }
                    }
                }

                if state.wechatReport.elapsedSeconds > 0 {
                    Text(String(format: "%.1fs", state.wechatReport.elapsedSeconds))
                        .font(.caption2)
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.45))
                        .fixedSize()
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 12)

            switch subTab {
            case .overview:
                overviewTab
            case .videos:
                videosTab
            case .files:
                filesTab
            case .duplicates:
                duplicatesTab
            case .images:
                imagesTab
            }

            if subTab != .overview {
                mediaActionBottomDock
            }
        }
    }

    private func subTabCount(_ tab: WeChatSubTab) -> Int? {
        switch tab {
        case .overview: return nil
        case .videos: return state.wechatVideos.count
        case .files: return state.wechatFiles.count
        case .duplicates: return filteredDuplicateGroups.count
        case .images: return state.wechatImages.count
        }
    }

    // MARK: - Sub-Tab 1: Overview & Safe Caches

    private var overviewTab: some View {
        let b = state.wechatReport.breakdown
        let total = max(Int64(1), b.totalBytes)

        let segments: [(label: String, bytes: Int64, color: Color, targetTab: WeChatSubTab?)] = [
            ("视频", b.videoBytes, ProDark.reviewAmber, .videos),
            ("聊天文件", b.fileBytes, ProDark.cautionOrange, .files),
            ("明文图片", b.imageBytes, ProDark.safeGreen, .images),
            ("安全缓存", b.safeCacheBytes, ProDark.safeGreen.opacity(0.62), nil),
            ("加密附件 (.dat)", b.encryptedAttachBytes, ProDark.manualGray, nil),
            ("加密数据库(锁定)", b.databaseBytes, ProDark.otherSlate, nil),
            ("其他", b.otherBytes, ProDark.trackMuted, nil)
        ].filter { $0.bytes > 0 }

        return ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                // Hero Storage Composition Card
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("微信本地总占用")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white.opacity(0.62))
                            Text(ByteFmt.string(b.totalBytes))
                                .font(.system(size: 32, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(.white)
                        }

                        Spacer()

                        HStack(spacing: 10) {
                            quickStatChip(
                                title: "可预览媒体/文件",
                                value: ByteFmt.string(b.videoBytes + b.fileBytes + b.imageBytes),
                                color: jadeAccent
                            )
                            if state.wechatTotalRedundantBytes > 0 {
                                quickStatChip(
                                    title: "重复文件可省",
                                    value: ByteFmt.string(state.wechatTotalRedundantBytes),
                                    color: ProDark.reviewAmber
                                )
                                .onTapGesture {
                                    SoundCue.playTick()
                                    subTab = .duplicates
                                }
                            }
                            quickStatChip(
                                title: "一键安全缓存",
                                value: ByteFmt.string(b.safeCacheBytes),
                                color: ProDark.safeGreen
                            )
                        }
                    }

                    // Stacked Proportional Bar
                    GeometryReader { geo in
                        HStack(spacing: 2) {
                            ForEach(Array(segments.enumerated()), id: \.offset) { _, seg in
                                let frac = Double(seg.bytes) / Double(total)
                                let width = max(4, geo.size.width * frac)
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(seg.color)
                                    .frame(width: width)
                                    .help("\(seg.label)：\(ByteFmt.string(seg.bytes))")
                            }
                        }
                    }
                    .frame(height: 12)
                    .clipShape(Capsule())

                    // Clickable Breakdown Tiles
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 155, maximum: 220), spacing: 10)], spacing: 10) {
                        ForEach(Array(segments.enumerated()), id: \.offset) { _, seg in
                            Button {
                                if let target = seg.targetTab {
                                    SoundCue.playTick()
                                    withAnimation(.spring(response: 0.25, dampingFraction: 0.82)) {
                                        subTab = target
                                    }
                                }
                            } label: {
                                HStack(spacing: 9) {
                                    Circle()
                                        .fill(seg.color)
                                        .frame(width: 9, height: 9)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(seg.label)
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(.white.opacity(0.72))
                                            .lineLimit(1)
                                        Text(ByteFmt.string(seg.bytes))
                                            .font(.system(size: 13.5, weight: .bold, design: .rounded))
                                            .monospacedDigit()
                                            .foregroundStyle(.white)
                                    }
                                    Spacer()
                                    if seg.targetTab != nil {
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 10, weight: .bold))
                                            .foregroundStyle(.white.opacity(0.42))
                                    }
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(Color.white.opacity(0.055))
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(20)
                .background(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(Color.black.opacity(0.20))
                )

                // Legacy 3.x / old_backup Redundancy Banner (HUGE real-world space saver!)
                if b.legacyBackupBytes >= 50_000_000 {
                    HStack(spacing: 14) {
                        ZStack {
                            Circle()
                                .fill(Color.orange.opacity(0.20))
                                .frame(width: 40, height: 40)
                            Image(systemName: "clock.arrow.circlepath")
                                .font(.system(size: 18, weight: .bold))
                                .foregroundStyle(.orange)
                        }

                        VStack(alignment: .leading, spacing: 3) {
                            Text("检测到旧版微信 3.x / 历史备份冗余：\(ByteFmt.string(b.legacyBackupBytes))")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(.white)
                            Text("升级微信 4.x 后会保留双份旧版数据。建议在微信「设置 → 存储空间 → 历史版本冗余数据」中一键释放，最安全彻底。")
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.72))
                        }

                        Spacer()

                        if let firstPath = b.legacyBackupPaths.first {
                            Button {
                                state.revealInFinder(URL(fileURLWithPath: firstPath))
                            } label: {
                                Text("定位目录")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.white.opacity(0.86))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background(Capsule().fill(Color.white.opacity(0.10)))
                            }
                            .buttonStyle(.plain)
                        }

                        Button {
                            state.openWeChatApp()
                        } label: {
                            Text("打开微信清理")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 7)
                                .background(Capsule().fill(Color.orange.opacity(0.88)))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(16)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(Color.orange.opacity(0.11))
                    )
                }

                // Safe Cache Cleanup Section
                if !state.wechatCacheItems.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("微信安全缓存（清理不影响聊天记录）")
                                .font(.system(size: 14.5, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                            Spacer()
                            Button {
                                SoundCue.playTick()
                                showCleanCacheConfirm = true
                            } label: {
                                Label(
                                    "清理已选缓存（\(ByteFmt.string(state.selectedWeChatCacheBytes))）",
                                    systemImage: state.deletionMode.icon
                                )
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 7)
                                .background(Capsule().fill(jadeAccent))
                            }
                            .buttonStyle(.plain)
                            .opacity(state.selectedWeChatCacheItems.isEmpty || state.isCleaning ? 0.45 : 1.0)
                            .disabled(state.selectedWeChatCacheItems.isEmpty || state.isCleaning)
                        }

                        VStack(spacing: 0) {
                            ForEach(Array(state.wechatCacheItems.enumerated()), id: \.element.id) { idx, cache in
                                HStack(spacing: 12) {
                                    CircularCheckButton(isChecked: cache.isSelected, accent: jadeAccent) {
                                        state.toggleWeChatCacheSelection(id: cache.id)
                                    }

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(cache.name)
                                            .font(.system(size: 13.5, weight: .semibold))
                                            .foregroundStyle(.white)
                                        Text("\(cache.detail) · \(cache.fileCount) 个文件")
                                            .font(.caption)
                                            .foregroundStyle(.white.opacity(0.54))
                                            .lineLimit(1)
                                    }

                                    Spacer()

                                    Text(ByteFmt.string(cache.sizeBytes))
                                        .font(.system(size: 13.5, weight: .bold, design: .rounded))
                                        .monospacedDigit()
                                        .foregroundStyle(.white)

                                    Button {
                                        state.revealInFinder(cache.url)
                                    } label: {
                                        Image(systemName: "folder")
                                            .font(.caption)
                                            .foregroundStyle(.white.opacity(0.65))
                                            .frame(width: 26, height: 26)
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)

                                if idx < state.wechatCacheItems.count - 1 {
                                    Rectangle()
                                        .fill(Color.white.opacity(0.055))
                                        .frame(height: 0.5)
                                        .padding(.leading, 46)
                                }
                            }
                        }
                        .background(
                            RoundedRectangle(cornerRadius: 15, style: .continuous)
                                .fill(Color.black.opacity(0.18))
                        )
                    }
                }

                // By-Contact Official Guide + Top Encrypted Session Clues
                HStack(alignment: .top, spacing: 14) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            Image(systemName: "person.2.crop.square.stack.fill")
                                .foregroundStyle(jadeAccent)
                            Text("按「具体联系人 / 群聊」删整段对话")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(.white)
                        }

                        Text("联系人与消息索引由微信 SQLCipher 4 加密保护。如需精准删掉与某个人的全部对话或加密图片，请直接用微信内置管理（同步清理索引，零损坏风险）：")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.66))
                            .fixedSize(horizontal: false, vertical: true)

                        Text("微信左下角 ≡ 菜单 → 设置 → 账号与存储 / 通用 → 存储空间 → 管理")
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .foregroundStyle(jadeAccent)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 7)
                            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(jadeAccent.opacity(0.12)))

                        Button {
                            SoundCue.playTick()
                            state.openWeChatApp()
                        } label: {
                            Label("立即打开微信客户端", systemImage: "arrow.up.forward.app.fill")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 7)
                                .background(Capsule().fill(Color.white.opacity(0.14)))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(Color.black.opacity(0.18))
                    )

                    if !state.wechatReport.sessionClusters.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("大体积会话目录线索 Top \(min(6, state.wechatReport.sessionClusters.count))")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(.white)
                                Spacer()
                                Text("仅作只读参考")
                                    .font(.caption2)
                                    .foregroundStyle(.white.opacity(0.45))
                            }

                            ForEach(Array(state.wechatReport.sessionClusters.prefix(6))) { cluster in
                                HStack(spacing: 8) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text("会话 #\(cluster.sessionHash.prefix(8))")
                                                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                                .foregroundStyle(.white.opacity(0.90))
                                            Text("\(cluster.fileCount) 项")
                                                .font(.caption2)
                                                .foregroundStyle(.white.opacity(0.48))
                                        }
                                        if !cluster.sampleNames.isEmpty {
                                            Text("含文件：\(cluster.sampleNames.prefix(2).joined(separator: "、"))")
                                                .font(.caption2)
                                                .foregroundStyle(jadeAccent.opacity(0.86))
                                                .lineLimit(1)
                                        } else {
                                            Text("含加密附件 \(ByteFmt.compactGB(cluster.encryptedBytes)) · 活跃至 \(ByteFmt.relativeDate(cluster.newestDate))")
                                                .font(.caption2)
                                                .foregroundStyle(.white.opacity(0.50))
                                                .lineLimit(1)
                                        }
                                    }
                                    Spacer()
                                    Text(ByteFmt.compactGB(cluster.totalBytes))
                                        .font(.system(size: 12.5, weight: .bold, design: .rounded))
                                        .monospacedDigit()
                                        .foregroundStyle(.white)
                                    Button {
                                        state.revealInFinder(URL(fileURLWithPath: cluster.folderPath))
                                    } label: {
                                        Image(systemName: "folder")
                                            .font(.caption2)
                                            .foregroundStyle(.white.opacity(0.60))
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(.vertical, 4)
                            }
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(Color.black.opacity(0.18))
                        )
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 22)
        }
    }

    private func quickStatChip(title: String, value: String, color: Color) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.56))
            Text(value)
                .font(.system(size: 13.5, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(color)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color.white.opacity(0.06))
        )
    }

    // MARK: - Shared Media Filter Toolbar

    private func mediaToolbar(currentItems: [WeChatMediaItem], showFileTypes: Bool) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                // Search Box
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.50))
                    TextField("搜索文件名或月份 (如 2026-08)...", text: $searchText)
                        .textFieldStyle(.plain)
                        .font(.caption)
                        .foregroundStyle(.white)
                    if !searchText.isEmpty {
                        Button {
                            searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.45))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Capsule().fill(Color.white.opacity(0.08)))
                .frame(maxWidth: 250)

                // Age Filter
                Menu {
                    ForEach(WeChatAgeFilter.allCases) { f in
                        Button {
                            ageFilter = f
                        } label: {
                            HStack {
                                Text(f.rawValue)
                                if ageFilter == f { Image(systemName: "checkmark") }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "calendar")
                            .font(.caption2)
                        Text(ageFilter.rawValue)
                            .font(.caption.weight(.medium))
                    }
                    .foregroundStyle(.white.opacity(ageFilter == .all ? 0.78 : 1.0))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(ageFilter == .all ? Color.white.opacity(0.08) : jadeAccent.opacity(0.28)))
                }
                .menuStyle(.borderlessButton)

                // Sort Order
                Menu {
                    ForEach(WeChatSortOrder.allCases) { order in
                        Button {
                            sortOrder = order
                        } label: {
                            HStack {
                                Text(order.rawValue)
                                if sortOrder == order { Image(systemName: "checkmark") }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.up.arrow.down")
                            .font(.caption2)
                        Text(sortOrder.rawValue)
                            .font(.caption.weight(.medium))
                    }
                    .foregroundStyle(.white.opacity(0.82))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Color.white.opacity(0.08)))
                }
                .menuStyle(.borderlessButton)

                Spacer()

                // Quick Select Menu
                Menu {
                    Button("勾选当前列表 ≥ 50 MB") {
                        let ids = currentItems.filter { $0.sizeBytes >= 50_000_000 }.map(\.id)
                        state.selectWeChatItems(ids: ids, selected: true)
                    }
                    Button("勾选当前列表 ≥ 10 MB") {
                        let ids = currentItems.filter { $0.sizeBytes >= 10_000_000 }.map(\.id)
                        state.selectWeChatItems(ids: ids, selected: true)
                    }
                    Button("勾选 6 个月前的项目") {
                        if let cutoff = WeChatAgeFilter.olderThan6M.cutoffDate {
                            let ids = currentItems.filter { $0.modifiedDate <= cutoff }.map(\.id)
                            state.selectWeChatItems(ids: ids, selected: true)
                        }
                    }
                    Divider()
                    Button("全选当前列表 (\(currentItems.count) 项)") {
                        state.selectWeChatItems(ids: currentItems.map(\.id), selected: true)
                    }
                    Button("取消当前列表勾选") {
                        state.selectWeChatItems(ids: currentItems.map(\.id), selected: false)
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "checklist")
                            .font(.caption2)
                        Text("快捷勾选")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(.white.opacity(0.88))
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Color.white.opacity(0.10)))
                }
                .menuStyle(.borderlessButton)

                Text("\(currentItems.count) 项 · \(ByteFmt.compactGB(currentItems.reduce(0) { $0 + $1.sizeBytes }))")
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.62))
            }

            if showFileTypes {
                HStack(spacing: 6) {
                    ForEach(WeChatFileSubFilter.allCases) { kind in
                        let active = (fileSubFilter == kind)
                        Button {
                            SoundCue.playTick()
                            fileSubFilter = kind
                        } label: {
                            Text(kind.rawValue)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white.opacity(active ? 1.0 : 0.68))
                                .padding(.horizontal, 11)
                                .padding(.vertical, 5)
                                .background(Capsule().fill(active ? Color(red: 0.24, green: 0.72, blue: 1.0).opacity(0.35) : Color.white.opacity(0.06)))
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 10)
    }

    // MARK: - Sub-Tab 2: Videos Gallery

    private var videosTab: some View {
        let items = filteredVideos
        return VStack(spacing: 0) {
            mediaToolbar(currentItems: items, showFileTypes: false)

            if items.isEmpty {
                ContentUnavailableView(
                    "未找到符合条件的微信视频",
                    systemImage: "film",
                    description: Text("尝试放宽筛选条件，或查看「文件雷达」与其他分类。")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 196, maximum: 245), spacing: 14)], spacing: 14) {
                        ForEach(items) { item in
                            WeChatVideoCard(
                                item: item,
                                accent: jadeAccent,
                                onToggle: {
                                    state.toggleWeChatMediaSelection(id: item.id, kind: .video)
                                },
                                onPreview: {
                                    SoundCue.playTick()
                                    previewingVideo = item
                                },
                                onReveal: {
                                    state.revealInFinder(item.url)
                                }
                            )
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 18)
                }
            }
        }
    }

    // MARK: - Sub-Tab 3: Files Radar

    private var filesTab: some View {
        let items = filteredFiles
        return VStack(spacing: 0) {
            mediaToolbar(currentItems: items, showFileTypes: true)

            if items.isEmpty {
                ContentUnavailableView(
                    "未找到符合条件的聊天文件",
                    systemImage: "doc.text",
                    description: Text("收发过的 PDF、文档、压缩包、安装包会在此按原文件名展示。")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                            HStack(spacing: 12) {
                                CircularCheckButton(isChecked: item.isSelected, accent: jadeAccent) {
                                    state.toggleWeChatMediaSelection(id: item.id, kind: .file)
                                }

                                Image(nsImage: NSWorkspace.shared.icon(forFile: item.path))
                                    .resizable()
                                    .frame(width: 28, height: 28)

                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(item.name)
                                            .font(.system(size: 13.5, weight: .semibold))
                                            .foregroundStyle(.white)
                                            .lineLimit(1)
                                        if item.duplicateGroupID != nil {
                                            Text("重复")
                                                .font(.system(size: 9.5, weight: .bold))
                                                .foregroundStyle(.orange)
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 1.5)
                                                .background(Capsule().fill(Color.orange.opacity(0.18)))
                                        }
                                        if item.isLegacy {
                                            Text("旧版")
                                                .font(.system(size: 9.5, weight: .bold))
                                                .foregroundStyle(.white.opacity(0.70))
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 1.5)
                                                .background(Capsule().fill(Color.white.opacity(0.10)))
                                        }
                                    }

                                    Text("\(item.monthKey) · \(item.fileExtension.uppercased()) · \(ByteFmt.relativeDate(item.modifiedDate))")
                                        .font(.caption)
                                        .foregroundStyle(.white.opacity(0.50))
                                        .lineLimit(1)
                                }
                                .contentShape(Rectangle())
                                .onTapGesture(count: 2) {
                                    QuickLookCoordinator.shared.preview(item.url)
                                }

                                Spacer()

                                Text(ByteFmt.string(item.sizeBytes))
                                    .font(.system(size: 13.5, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(.white)
                                    .frame(width: 84, alignment: .trailing)

                                Button {
                                    SoundCue.playTick()
                                    QuickLookCoordinator.shared.preview(item.url)
                                } label: {
                                    Image(systemName: "eye")
                                        .font(.caption)
                                        .foregroundStyle(.white.opacity(0.74))
                                        .frame(width: 26, height: 26)
                                }
                                .buttonStyle(.plain)
                                .help("快速预览 (QuickLook)")

                                Button {
                                    state.revealInFinder(item.url)
                                } label: {
                                    Image(systemName: "folder")
                                        .font(.caption)
                                        .foregroundStyle(.white.opacity(0.68))
                                        .frame(width: 26, height: 26)
                                }
                                .buttonStyle(.plain)
                                .help("在访达中显示")
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(item.isSelected ? Color.white.opacity(0.07) : Color.clear)

                            if idx < items.count - 1 {
                                Rectangle()
                                    .fill(Color.white.opacity(0.055))
                                    .frame(height: 0.5)
                                    .padding(.leading, 56)
                            }
                        }
                    }
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(Color.black.opacity(0.18))
                    )
                    .padding(.horizontal, 24)
                    .padding(.bottom, 18)
                }
            }
        }
    }

    // MARK: - Sub-Tab 4: Duplicate Files

    private var duplicatesTab: some View {
        let groups = filteredDuplicateGroups
        let savable = groups.reduce(Int64(0)) { $0 + $1.redundantBytes }

        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("跨群 / 重复收发文件查重")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.white)
                    Text("发现 \(groups.count) 组完全一致的重复文件，每组保留最新 1 份即可省下 \(ByteFmt.string(savable))")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.64))
                }
                Spacer()
                if !groups.isEmpty {
                    Button {
                        SoundCue.playTick()
                        state.selectSmartWeChatDuplicates()
                    } label: {
                        Label("智能保留最新 1 份，勾选多余副本", systemImage: "wand.and.stars")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Capsule().fill(jadeAccent))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 12)

            if groups.isEmpty {
                ContentUnavailableView(
                    "未发现重复的大体积视频或文件",
                    systemImage: "checkmark.seal",
                    description: Text("已对全部 ≥ 100 KB 的明文视频、文件与图片完成字节指纹比对。")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 12) {
                        ForEach(groups) { group in
                            let copies = group.itemIDs.compactMap { state.weChatMediaItem(byID: $0) }
                            if copies.count >= 2 {
                                VStack(alignment: .leading, spacing: 0) {
                                    HStack(spacing: 8) {
                                        Image(systemName: group.kind.icon)
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(group.kind.color)
                                        Text(group.representativeName)
                                            .font(.system(size: 13.5, weight: .bold))
                                            .foregroundStyle(.white)
                                            .lineLimit(1)
                                        Text("\(copies.count) 份")
                                            .font(.caption2.weight(.bold))
                                            .foregroundStyle(.orange)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 2)
                                            .background(Capsule().fill(Color.orange.opacity(0.18)))
                                        Spacer()
                                        Text("可省 \(ByteFmt.string(group.redundantBytes))")
                                            .font(.caption.weight(.bold))
                                            .monospacedDigit()
                                            .foregroundStyle(jadeAccent)
                                    }
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 10)
                                    .background(Color.white.opacity(0.04))

                                    ForEach(Array(copies.enumerated()), id: \.element.id) { idx, copy in
                                        HStack(spacing: 10) {
                                            CircularCheckButton(isChecked: copy.isSelected, accent: jadeAccent) {
                                                state.toggleWeChatMediaSelectionByID(copy.id)
                                            }

                                            VStack(alignment: .leading, spacing: 2) {
                                                HStack(spacing: 6) {
                                                    Text(copy.name)
                                                        .font(.caption.weight(.semibold))
                                                        .foregroundStyle(.white.opacity(0.92))
                                                        .lineLimit(1)
                                                    if idx == 0 {
                                                        Text("最新 · 建议保留")
                                                            .font(.system(size: 9.5, weight: .bold))
                                                            .foregroundStyle(jadeAccent)
                                                            .padding(.horizontal, 6)
                                                            .padding(.vertical, 1.5)
                                                            .background(Capsule().fill(jadeAccent.opacity(0.16)))
                                                    }
                                                }
                                                Text("\(copy.monthKey) · \(ByteFmt.relativeDate(copy.modifiedDate)) · \(copy.path.replacingOccurrences(of: FileManager.default.homeDirectoryForCurrentUser.path, with: "~"))")
                                                    .font(.caption2)
                                                    .foregroundStyle(.white.opacity(0.46))
                                                    .lineLimit(1)
                                                    .truncationMode(.middle)
                                            }

                                            Spacer()

                                            Text(ByteFmt.string(copy.sizeBytes))
                                                .font(.caption.weight(.semibold))
                                                .monospacedDigit()
                                                .foregroundStyle(.white.opacity(0.80))

                                            Button {
                                                SoundCue.playTick()
                                                previewItem(copy)
                                            } label: {
                                                Image(systemName: copy.kind == .video ? "play.circle" : "eye")
                                                    .font(.caption)
                                                    .foregroundStyle(.white.opacity(0.75))
                                                    .frame(width: 24, height: 24)
                                            }
                                            .buttonStyle(.plain)
                                            .help("预览")

                                            Button {
                                                state.revealInFinder(copy.url)
                                            } label: {
                                                Image(systemName: "folder")
                                                    .font(.caption)
                                                    .foregroundStyle(.white.opacity(0.62))
                                                    .frame(width: 24, height: 24)
                                            }
                                            .buttonStyle(.plain)
                                            .help("在访达中显示")
                                        }
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 8)
                                        .background(copy.isSelected ? Color.white.opacity(0.06) : Color.clear)

                                        if idx < copies.count - 1 {
                                            Rectangle()
                                                .fill(Color.white.opacity(0.05))
                                                .frame(height: 0.5)
                                                .padding(.leading, 46)
                                        }
                                    }
                                }
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .background(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .fill(Color.black.opacity(0.18))
                                )
                            }
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 18)
                }
            }
        }
    }

    // MARK: - Sub-Tab 5: Plaintext Images Gallery

    private var imagesTab: some View {
        let items = filteredImages
        return VStack(spacing: 0) {
            if state.wechatReport.breakdown.encryptedAttachBytes > 0 {
                HStack(spacing: 8) {
                    Image(systemName: "lock.fill")
                        .font(.caption)
                        .foregroundStyle(Color(red: 0.72, green: 0.54, blue: 1.0))
                    Text("此处展示微信目录中的标准明文图片；另有 \(ByteFmt.string(state.wechatReport.breakdown.encryptedAttachBytes)) 为微信 4.x 加密图片（.dat），请在微信「存储空间管理」按聊天对象清理。")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.72))
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.white.opacity(0.055))
                )
                .padding(.horizontal, 24)
                .padding(.bottom, 10)
            }

            mediaToolbar(currentItems: items, showFileTypes: false)

            if items.isEmpty {
                ContentUnavailableView(
                    "未发现标准明文大图",
                    systemImage: "photo.stack",
                    description: Text("微信 4.x 的聊天图片大多以加密 .dat 存储，请在微信内置「存储空间管理」按人清理。")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 144, maximum: 180), spacing: 10)], spacing: 10) {
                        ForEach(items) { item in
                            WeChatImageTile(
                                item: item,
                                accent: jadeAccent,
                                onToggle: {
                                    state.toggleWeChatMediaSelection(id: item.id, kind: .image)
                                },
                                onPreview: {
                                    SoundCue.playTick()
                                    previewingImage = item
                                }
                            )
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 18)
                }
            }
        }
    }

    // MARK: - Bottom Action Dock

    private var mediaActionBottomDock: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text("已选 \(state.selectedWeChatMediaItems.count) 个文件 · 预计释放 \(ByteFmt.string(state.selectedWeChatMediaBytes))")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .monospacedDigit()
                Text("方式：\(state.deletionMode.rawValue) · 数据库受底层锁死保护")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.54))
            }

            Spacer()

            if !state.selectedWeChatMediaItems.isEmpty {
                Button {
                    SoundCue.playTick()
                    state.clearWeChatMediaSelection()
                } label: {
                    Text("清空勾选")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.76))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(Color.white.opacity(0.09)))
                }
                .buttonStyle(.plain)
            }

            Button {
                SoundCue.playTick()
                showCleanMediaConfirm = true
            } label: {
                Label(
                    state.deletionMode == .moveToTrash ? "移至废纸篓" : "彻底删除",
                    systemImage: state.deletionMode.icon
                )
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 7.5)
                .background(
                    Capsule().fill(
                        state.deletionMode == .moveToTrash
                            ? ProDark.safeGreenFill
                            : ProDark.destructiveRed
                    )
                )
            }
            .buttonStyle(.plain)
            .opacity(state.selectedWeChatMediaItems.isEmpty || state.isCleaning ? 0.42 : 1.0)
            .disabled(state.selectedWeChatMediaItems.isEmpty || state.isCleaning)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 11)
        .background(ProDark.dockBg)
        .overlay(alignment: .top) {
            Rectangle().fill(ProDark.hairline).frame(height: 1)
        }
    }

    private func previewItem(_ item: WeChatMediaItem) {
        switch item.kind {
        case .video: previewingVideo = item
        case .image: previewingImage = item
        case .file: QuickLookCoordinator.shared.preview(item.url)
        }
    }
}

// MARK: - Visual Video Card (Async Frame Thumbnail + Duration Badge + Hover Play)

private struct WeChatVideoCard: View {
    let item: WeChatMediaItem
    let accent: Color
    let onToggle: () -> Void
    let onPreview: () -> Void
    let onReveal: () -> Void

    @State private var thumbnail: NSImage?
    @State private var durationSeconds: Double?
    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                Color.black.opacity(0.38)

                if let thumb = thumbnail {
                    Image(nsImage: thumb)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    Image(systemName: "film")
                        .font(.system(size: 26))
                        .foregroundStyle(.white.opacity(0.28))
                }

                // Subtle bottom readability gradient
                LinearGradient(
                    colors: [.clear, Color.black.opacity(0.68)],
                    startPoint: .center,
                    endPoint: .bottom
                )

                // Center Play Icon on Hover
                Image(systemName: "play.circle.fill")
                    .font(.system(size: 36))
                    .foregroundStyle(.white.opacity(isHovered ? 0.95 : 0.65))
                    .shadow(color: .black.opacity(0.45), radius: 8)
                    .scaleEffect(isHovered ? 1.08 : 1.0)
                    .animation(.spring(response: 0.22, dampingFraction: 0.72), value: isHovered)

                // Badges Overlay
                VStack {
                    HStack {
                        CircularCheckButton(isChecked: item.isSelected, accent: accent, action: onToggle)
                        Spacer()
                        if item.duplicateGroupID != nil {
                            Text("重复")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Color.orange.opacity(0.88)))
                        }
                    }
                    Spacer()
                    HStack {
                        Text(ByteFmt.string(item.sizeBytes))
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(Capsule().fill(Color.black.opacity(0.58)))
                        Spacer()
                        if let sec = durationSeconds {
                            Text(formatDuration(sec))
                                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2.5)
                                .background(Capsule().fill(Color.black.opacity(0.58)))
                        }
                    }
                }
                .padding(8)
            }
            .frame(height: 124)
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .onTapGesture { onPreview() }

            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text("\(item.monthKey) · \(ByteFmt.relativeDate(item.modifiedDate))")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.52))
                }
                Spacer()
                Button(action: onReveal) {
                    Image(systemName: "folder")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.62))
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .help("在访达中显示")
            }
            .padding(.horizontal, 4)
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(item.isSelected ? accent.opacity(0.16) : Color.black.opacity(0.20))
        )
        .onHover { isHovered = $0 }
        .task(id: item.id) {
            if let cached = MediaThumbnailCache.shared.cachedImage(for: item.path) {
                thumbnail = cached
                durationSeconds = MediaThumbnailCache.shared.cachedDuration(for: item.path)
            } else {
                let res = await MediaThumbnailCache.shared.loadVideoThumbnail(for: item.url)
                thumbnail = res.image
                durationSeconds = res.duration
            }
        }
    }

    private func formatDuration(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        let m = total / 60
        let s = total % 60
        return String(format: "%02d:%02d", m, s)
    }
}

// MARK: - Visual Image Grid Tile

private struct WeChatImageTile: View {
    let item: WeChatMediaItem
    let accent: Color
    let onToggle: () -> Void
    let onPreview: () -> Void

    @State private var thumbnail: NSImage?

    var body: some View {
        ZStack {
            Color.black.opacity(0.32)

            if let thumb = thumbnail {
                Image(nsImage: thumb)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: "photo")
                    .font(.title3)
                    .foregroundStyle(.white.opacity(0.26))
            }

            LinearGradient(
                colors: [.clear, Color.black.opacity(0.62)],
                startPoint: .center,
                endPoint: .bottom
            )

            VStack {
                HStack {
                    CircularCheckButton(isChecked: item.isSelected, accent: accent, action: onToggle)
                    Spacer()
                }
                Spacer()
                HStack {
                    Text(ByteFmt.string(item.sizeBytes))
                        .font(.system(size: 10.5, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                    Spacer()
                    Text(item.monthKey)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.75))
                }
            }
            .padding(7)
        }
        .frame(height: 144)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(item.isSelected ? accent : .clear, lineWidth: 2)
        )
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onTapGesture { onPreview() }
        .task(id: item.id) {
            if let cached = MediaThumbnailCache.shared.cachedImage(for: item.path) {
                thumbnail = cached
            } else {
                thumbnail = await MediaThumbnailCache.shared.loadImageThumbnail(for: item.url)
            }
        }
    }
}

// MARK: - In-App Built-In Video Player Overlay

private struct WeChatVideoPreviewOverlay: View {
    let item: WeChatMediaItem
    let isSelected: Bool
    let onToggleSelect: () -> Void
    let onReveal: () -> Void
    let onDismiss: () -> Void

    @State private var player: AVPlayer?

    var body: some View {
        ZStack {
            Color.black.opacity(0.72)
                .ignoresSafeArea()
                .onTapGesture { onDismiss() }

            VStack(spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name)
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text("\(ByteFmt.string(item.sizeBytes)) · \(item.monthKey) · \(ByteFmt.relativeDate(item.modifiedDate))")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.62))
                    }
                    Spacer()
                    Button(action: onDismiss) {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(Color.white.opacity(0.14)))
                    }
                    .buttonStyle(.plain)
                }

                if let p = player {
                    VideoPlayer(player: p)
                        .frame(minWidth: 580, minHeight: 340, maxHeight: 440)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                } else {
                    ProgressView()
                        .frame(width: 580, height: 340)
                }

                HStack(spacing: 10) {
                    Button(action: onReveal) {
                        Label("在访达中显示", systemImage: "folder")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.86))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Capsule().fill(Color.white.opacity(0.12)))
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    Button(action: onToggleSelect) {
                        Label(
                            isSelected ? "已加入清理列表（点击取消）" : "加入清理列表",
                            systemImage: isSelected ? "checkmark.circle.fill" : "plus.circle"
                        )
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(isSelected ? Color(red: 0.12, green: 0.86, blue: 0.56) : Color.white.opacity(0.16)))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(22)
            .frame(maxWidth: 720)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(ProDark.cardBg)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(ProDark.hairlineStrong, lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.55), radius: 32, y: 14)
        }
        .onAppear {
            let p = AVPlayer(url: item.url)
            player = p
            p.play()
        }
        .onDisappear {
            player?.pause()
            player = nil
        }
    }
}

// MARK: - In-App Image Lightbox Overlay

private struct WeChatImageLightboxOverlay: View {
    let item: WeChatMediaItem
    let isSelected: Bool
    let onToggleSelect: () -> Void
    let onReveal: () -> Void
    let onDismiss: () -> Void

    @State private var fullImage: NSImage?

    var body: some View {
        ZStack {
            Color.black.opacity(0.76)
                .ignoresSafeArea()
                .onTapGesture { onDismiss() }

            VStack(spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name)
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text("\(ByteFmt.string(item.sizeBytes)) · \(item.monthKey) · \(ByteFmt.relativeDate(item.modifiedDate))")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.62))
                    }
                    Spacer()
                    Button(action: onDismiss) {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(Color.white.opacity(0.14)))
                    }
                    .buttonStyle(.plain)
                }

                Group {
                    if let img = fullImage {
                        Image(nsImage: img)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                    } else {
                        ProgressView()
                    }
                }
                .frame(maxWidth: 680, maxHeight: 440)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                HStack(spacing: 10) {
                    Button(action: onReveal) {
                        Label("在访达中显示", systemImage: "folder")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.86))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Capsule().fill(Color.white.opacity(0.12)))
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    Button(action: onToggleSelect) {
                        Label(
                            isSelected ? "已加入清理列表（点击取消）" : "加入清理列表",
                            systemImage: isSelected ? "checkmark.circle.fill" : "plus.circle"
                        )
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(isSelected ? Color(red: 0.12, green: 0.86, blue: 0.56) : Color.white.opacity(0.16)))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(22)
            .frame(maxWidth: 740)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(ProDark.cardBg)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(ProDark.hairlineStrong, lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.55), radius: 32, y: 14)
        }
        .task(id: item.id) {
            fullImage = await MediaThumbnailCache.shared.loadImageThumbnail(for: item.url, maxPixelSize: 1400)
        }
    }
}
