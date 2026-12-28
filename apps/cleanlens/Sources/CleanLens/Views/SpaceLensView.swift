import AppKit
import SwiftUI

// MARK: - CleanMyMac-Style Spiral Circle Packer for Interactive Space Bubbles!

private struct PackedBubble: Identifiable {
    let id: String
    let node: SpaceNode
    let center: CGPoint
    let radius: CGFloat
    let colorPair: [Color]
}

private enum BubblePacker {
    // Calm Apple Pro Dark tonal bubble palettes (muted charcoal + restrained warm amber/sage accents)
    static let palettes: [[Color]] = [
        [Color(red: 0.34, green: 0.25, blue: 0.14), Color(red: 0.22, green: 0.16, blue: 0.10)],
        [Color(red: 0.15, green: 0.28, blue: 0.20), Color(red: 0.10, green: 0.19, blue: 0.14)],
        [Color(red: 0.23, green: 0.23, blue: 0.26), Color(red: 0.16, green: 0.16, blue: 0.18)],
        [Color(red: 0.28, green: 0.24, blue: 0.18), Color(red: 0.19, green: 0.16, blue: 0.12)],
        [Color(red: 0.18, green: 0.24, blue: 0.26), Color(red: 0.12, green: 0.16, blue: 0.18)],
        [Color(red: 0.26, green: 0.26, blue: 0.29), Color(red: 0.18, green: 0.18, blue: 0.20)]
    ]

    static func pack(nodes: [SpaceNode], in size: CGSize) -> [PackedBubble] {
        let topNodes = Array(nodes.prefix(15))
        guard !topNodes.isEmpty, size.width > 80, size.height > 80 else { return [] }

        let maxBytes = max(1.0, Double(topNodes[0].sizeBytes))
        let minDim = min(size.width, size.height)
        let maxR = min(minDim * 0.23, 86.0)
        let minR: CGFloat = 24.0
        let padding: CGFloat = 7.0

        var placed: [(node: SpaceNode, x: CGFloat, y: CGFloat, r: CGFloat, palette: [Color])] = []

        for (index, node) in topNodes.enumerated() {
            let ratio = sqrt(Double(node.sizeBytes) / maxBytes)
            let r = max(minR, minR + CGFloat(ratio) * (maxR - minR))
            let palette = palettes[index % palettes.count]

            if placed.isEmpty {
                placed.append((node, 0, 0, r, palette))
                continue
            }

            // Golden-angle spiral search for tight organic packing
            var bestX: CGFloat = 0
            var bestY: CGFloat = 0
            var found = false

            for step in 1..<900 {
                let angle = CGFloat(step) * 0.42
                let dist = CGFloat(step) * 0.75
                let cx = cos(angle) * dist
                let cy = sin(angle) * dist

                var overlaps = false
                for other in placed {
                    let dx = cx - other.x
                    let dy = cy - other.y
                    let minDist = r + other.r + padding
                    if dx * dx + dy * dy < minDist * minDist {
                        overlaps = true
                        break
                    }
                }
                if !overlaps {
                    bestX = cx
                    bestY = cy
                    found = true
                    break
                }
            }
            if found {
                placed.append((node, bestX, bestY, r, palette))
            }
        }

        // Normalize bounding box to fit gracefully inside `size`
        var minX = CGFloat.greatestFiniteMagnitude
        var maxX = -CGFloat.greatestFiniteMagnitude
        var minY = CGFloat.greatestFiniteMagnitude
        var maxY = -CGFloat.greatestFiniteMagnitude
        for p in placed {
            minX = min(minX, p.x - p.r)
            maxX = max(maxX, p.x + p.r)
            minY = min(minY, p.y - p.r)
            maxY = max(maxY, p.y + p.r)
        }

        let spanW = max(1, maxX - minX)
        let spanH = max(1, maxY - minY)
        let availW = size.width - 28
        let availH = size.height - 28
        let scale = min(1.0, min(availW / spanW, availH / spanH))
        let midX = (minX + maxX) / 2
        let midY = (minY + maxY) / 2

        return placed.map { p in
            PackedBubble(
                id: p.node.id,
                node: p.node,
                center: CGPoint(
                    x: size.width / 2 + (p.x - midX) * scale,
                    y: size.height / 2 + (p.y - midY) * scale
                ),
                radius: max(18, p.r * scale),
                colorPair: p.palette
            )
        }
    }
}

// MARK: - Space Lens & Large Files View

struct SpaceLensView: View {
    @EnvironmentObject private var state: AppState

    enum SubTab: String, CaseIterable, Identifiable {
        case directoryTree = "空间气泡透镜"
        case largeFiles = "大文件雷达"
        var id: String { rawValue }
    }

    @State private var subTab: SubTab = .directoryTree
    @State private var pendingDeleteNode: SpaceNode?
    @State private var hoveredNodeID: String?
    @State private var kindFilter: LargeFileKind = .all
    @State private var showBatchCleanConfirm = false

    private var totalCurrentDirBytes: Int64 {
        max(1, state.spaceNodes.reduce(0) { $0 + $1.sizeBytes })
    }

    private var filteredLargeFiles: [LargeFileItem] {
        state.largeFiles.filter { kindFilter == .all || $0.kind == kindFilter }
    }

    private var selectedLargeFiles: [LargeFileItem] {
        state.largeFiles.filter { $0.isSelected }
    }

    private var selectedLargeBytes: Int64 {
        selectedLargeFiles.reduce(0) { $0 + $1.sizeBytes }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header (Minimal & Clean — no marketing fluff or wireframe outlines)
            HStack(spacing: 14) {
                Text("空间透镜")
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)

                Spacer()

                HStack(spacing: 4) {
                    ForEach(SubTab.allCases) { tab in
                        let active = (subTab == tab)
                        Button {
                            SoundCue.playTick()
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                                subTab = tab
                            }
                        } label: {
                            Text(tab.rawValue)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white.opacity(active ? 1.0 : 0.62))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(active ? Color.white.opacity(0.18) : Color.clear))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(3)
                .background(Capsule().fill(Color.white.opacity(0.07)))

                if subTab == .directoryTree {
                    Button {
                        SoundCue.playTick()
                        state.scanSpaceLens(at: state.spaceLensPath, forceRefresh: true)
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .foregroundStyle(.white)
                            .frame(width: 30, height: 30)
                            .background(Circle().fill(Color.white.opacity(0.10)))
                    }
                    .buttonStyle(.plain)
                    .disabled(state.isScanningSpace)
                } else {
                    Button {
                        SoundCue.playTick()
                        state.includeLibraryInLargeFiles.toggle()
                        state.scanLargeFilesNow()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: state.includeLibraryInLargeFiles ? "checkmark.circle.fill" : "circle")
                                .font(.caption)
                                .foregroundStyle(state.includeLibraryInLargeFiles ? ProDark.safeGreen : ProDark.textTertiary)
                            Text("含资源库")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(state.includeLibraryInLargeFiles ? ProDark.textPrimary : ProDark.textSecondary)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5.5)
                        .background(Capsule().fill(state.includeLibraryInLargeFiles ? ProDark.controlActive : Color.white.opacity(0.06)))
                    }
                    .buttonStyle(.plain)
                    .disabled(state.isScanningLargeFiles)
                    .help("开启后一并扫描 ~/Library 内的超大文件（如 Docker.raw、微信大视频、虚拟机 ISO 镜像等）")

                    Picker("阈值", selection: $state.largeFileThresholdMB) {
                        Text("≥ 50 MB").tag(50)
                        Text("≥ 100 MB").tag(100)
                        Text("≥ 500 MB").tag(500)
                        Text("≥ 1 GB").tag(1024)
                    }
                    .frame(width: 112)
                    .onChange(of: state.largeFileThresholdMB) { _, _ in
                        state.scanLargeFilesNow()
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 24)
            .padding(.bottom, 12)

            if subTab == .directoryTree {
                bubbleLensWorkspace
            } else {
                largeFilesWorkspace
            }
        }
        .onAppear {
            if !state.isScanningSpace {
                state.scanSpaceLens(at: state.spaceLensPath)
            }
        }
        .onChange(of: subTab) { _, newTab in
            if newTab == .largeFiles && !state.hasScannedLargeFiles && !state.isScanningLargeFiles {
                state.scanLargeFilesNow()
            }
        }
        .alert("确认清理「\(pendingDeleteNode?.name ?? "")」？", isPresented: Binding(
            get: { pendingDeleteNode != nil },
            set: { if !$0 { pendingDeleteNode = nil } }
        )) {
            Button("取消", role: .cancel) { pendingDeleteNode = nil }
            Button(state.deletionMode.shortLabel, role: .destructive) {
                if let node = pendingDeleteNode {
                    state.removeSpaceNode(node)
                }
                pendingDeleteNode = nil
            }
        } message: {
            if let node = pendingDeleteNode {
                Text("路径：\(node.path)\n占用：\(ByteFmt.string(node.sizeBytes))\n方式：\(state.deletionMode.rawValue)")
            }
        }
        .alert("确认清理选中的大文件？", isPresented: $showBatchCleanConfirm) {
            Button("取消", role: .cancel) {}
            Button(state.deletionMode.shortLabel, role: .destructive) {
                state.cleanSelectedLargeFiles(fromInstallers: false)
            }
        } message: {
            Text("将处理 \(selectedLargeFiles.count) 个大文件，预计释放 \(ByteFmt.string(selectedLargeBytes))。\n方式：\(state.deletionMode.rawValue)")
        }
    }

    // MARK: - Interactive CleanMyMac Space Bubble Map + Side List

    private var bubbleLensWorkspace: some View {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let quickRoots: [(String, URL)] = [
            ("主目录", home),
            ("下载", home.appendingPathComponent("Downloads")),
            ("资源库", home.appendingPathComponent("Library")),
            ("系统资源库", URL(fileURLWithPath: "/Library")),
            ("应用程序", URL(fileURLWithPath: "/Applications"))
        ]

        return VStack(spacing: 0) {
            // Breadcrumb & Quick Jump Strip
            HStack(spacing: 8) {
                if state.spaceLensPath.path != "/" && state.spaceLensPath.path != home.path {
                    Button {
                        SoundCue.playTick()
                        state.scanSpaceLens(at: state.spaceLensPath.deletingLastPathComponent())
                    } label: {
                        Label("返回上级", systemImage: "chevron.left")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(Color.white.opacity(0.14)))
                    }
                    .buttonStyle(.plain)
                }

                ForEach(quickRoots, id: \.0) { label, url in
                    let active = state.spaceLensPath.standardizedFileURL.path == url.standardizedFileURL.path
                    Button {
                        SoundCue.playTick()
                        state.scanSpaceLens(at: url)
                    } label: {
                        Text(label)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(active ? ProDark.textPrimary : ProDark.textSecondary)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 5)
                            .background(
                                Capsule().fill(active ? ProDark.controlActive : Color.white.opacity(0.045))
                            )
                    }
                    .buttonStyle(.plain)
                }

                Text(state.spaceLensPath.path.replacingOccurrences(of: home.path, with: "~"))
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(ProDark.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.head)

                Spacer()

                if state.isScanningSpace {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini).tint(ProDark.safeGreen)
                        Text(state.spaceScanProgressText.isEmpty ? "后台更新中..." : state.spaceScanProgressText)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(ProDark.safeGreen)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(ProDark.safeGreen.opacity(0.14)))
                } else if let updated = state.spaceCacheUpdatedAt, updated > Date.distantPast {
                    Text("更新于 \(ByteFmt.relativeDate(updated))")
                        .font(.caption2)
                        .foregroundStyle(ProDark.textTertiary)
                }

                Text("合计 \(ByteFmt.string(state.spaceNodes.reduce(0) { $0 + $1.sizeBytes }))")
                    .font(.caption.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(ProDark.textPrimary)
                    .help("按各目录 APFS 物理占用统计；若含 Git Worktree 等写时复制克隆，多目录合计可能大于磁盘实占")
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 12)

            if state.isScanningSpace && state.spaceNodes.isEmpty {
                VStack(spacing: 14) {
                    ProgressView().controlSize(.large).tint(.cyan)
                    Text(state.spaceScanProgressText.isEmpty ? "正在 12 核并发生成空间气泡图..." : state.spaceScanProgressText)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.75))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if state.spaceNodes.isEmpty {
                ContentUnavailableView("目录为空或无读取权限", systemImage: "folder.badge.questionmark")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                // Split: Left Open-Space Floating Bubbles (NO cage!) | Right Borderless Sleek List
                HStack(spacing: 14) {
                    GeometryReader { geo in
                        let bubbles = BubblePacker.pack(nodes: state.spaceNodes, in: geo.size)
                        ZStack {
                            ForEach(bubbles) { bubble in
                                bubbleView(bubble, canvasSize: geo.size)
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .animation(.spring(response: 0.55, dampingFraction: 0.78), value: state.spaceLensPath)
                    }

                    ScrollView(showsIndicators: false) {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(state.spaceNodes.enumerated()), id: \.element.id) { idx, node in
                                spaceNodeRow(node)
                                if idx < state.spaceNodes.count - 1 {
                                    Rectangle()
                                        .fill(Color.white.opacity(0.055))
                                        .frame(height: 0.5)
                                        .padding(.leading, 44)
                                        .padding(.trailing, 12)
                                }
                            }
                        }
                        .padding(.vertical, 6)
                    }
                    .frame(width: 288)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(ProDark.cardBg)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(ProDark.hairline, lineWidth: 0.5)
                    )
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 18)
            }
        }
    }

    private func bubbleView(_ bubble: PackedBubble, canvasSize: CGSize) -> some View {
        let isHovered = (hoveredNodeID == bubble.id)
        let d = bubble.radius * 2

        return Button {
            if bubble.node.isDirectory {
                SoundCue.playTick()
                hoveredNodeID = nil
                state.scanSpaceLens(at: bubble.node.url)
            } else {
                state.revealInFinder(bubble.node.url)
            }
        } label: {
            ZStack {
                // Crisp Pro Dark Tonal Sphere (zero neon glow)
                Circle()
                    .fill(
                        LinearGradient(
                            colors: bubble.colorPair,
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .opacity(isHovered ? 1.0 : 0.92)
                    .overlay(
                        Circle()
                            .strokeBorder(
                                isHovered ? ProDark.reviewAmber.opacity(0.85) : ProDark.hairlineStrong,
                                lineWidth: isHovered ? 1.8 : 1.0
                            )
                    )
                    .shadow(color: .black.opacity(isHovered ? 0.42 : 0.22), radius: isHovered ? 14 : 6, y: 3)

                VStack(spacing: 2) {
                    if d >= 66 {
                        Text(bubble.node.name)
                            .font(.system(size: min(13, max(9.5, d * 0.11)), weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: d * 0.78)
                    }
                    if d >= 44 {
                        Text(ByteFmt.compactGB(bubble.node.sizeBytes))
                            .font(.system(size: min(12, max(9, d * 0.10)), weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.white.opacity(0.92))
                    }
                }
            }
            .frame(width: d, height: d)
            .contentShape(Circle())
            .scaleEffect(isHovered ? 1.08 : 1.0)
            .animation(.spring(response: 0.24, dampingFraction: 0.64), value: isHovered)
        }
        .buttonStyle(.plain)
        .contentShape(Circle())
        .onHover { inside in
            if inside {
                hoveredNodeID = bubble.id
            } else if hoveredNodeID == bubble.id {
                hoveredNodeID = nil
            }
        }
        .help("\(bubble.node.name) · \(ByteFmt.string(bubble.node.sizeBytes))\(bubble.node.isDirectory ? "（点击钻入）" : "（点击在访达中显示）")")
        .offset(
            x: bubble.center.x - canvasSize.width / 2,
            y: bubble.center.y - canvasSize.height / 2
        )
        .zIndex(isHovered ? 20 : 1)
    }

    private func spaceNodeRow(_ node: SpaceNode) -> some View {
        let ratio = min(1.0, Double(node.sizeBytes) / Double(totalCurrentDirBytes))
        let isHovered = (hoveredNodeID == node.id)

        return HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: node.path))
                .resizable()
                .frame(width: 24, height: 24)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Text(node.name)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if node.isDirectory {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white.opacity(0.45))
                    }
                    Spacer()
                    Text(ByteFmt.compactGB(node.sizeBytes))
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.92))
                }

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(ProDark.trackMuted)
                        Capsule()
                            .fill(ratio > 0.25 ? ProDark.reviewAmber : ProDark.manualGray)
                            .frame(width: max(4, geo.size.width * ratio))
                    }
                }
                .frame(height: 4)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                if node.isDirectory {
                    SoundCue.playTick()
                    state.scanSpaceLens(at: node.url)
                }
            }

            Button {
                state.revealInFinder(node.url)
            } label: {
                Image(systemName: "folder")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.70))
            }
            .buttonStyle(.plain)
            .help("在访达中显示")

            Button {
                pendingDeleteNode = node
            } label: {
                Image(systemName: "trash")
                    .font(.caption)
                    .foregroundStyle(ProDark.destructiveRed.opacity(0.85))
            }
            .buttonStyle(.plain)
            .help(state.deletionMode.shortLabel)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(isHovered ? Color.white.opacity(0.11) : Color.clear)
        )
        .padding(.horizontal, 6)
        .onHover { inside in
            hoveredNodeID = inside ? node.id : (hoveredNodeID == node.id ? nil : hoveredNodeID)
        }
    }

    // MARK: - Large Files Radar Workspace

    private var largeFilesWorkspace: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                ForEach(LargeFileKind.allCases) { kind in
                    let active = (kindFilter == kind)
                    Button {
                        SoundCue.playTick()
                        kindFilter = kind
                    } label: {
                        Text(kind.rawValue)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(active ? ProDark.textPrimary : ProDark.textSecondary)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 5.5)
                            .background(Capsule().fill(active ? ProDark.controlActive : Color.white.opacity(0.045)))
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                Text("共 \(filteredLargeFiles.count) 个文件")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.60))
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 10)

            if state.isScanningLargeFiles {
                VStack(spacing: 12) {
                    ProgressView().controlSize(.large).tint(.cyan)
                    Text("正在扫描 ≥ \(state.largeFileThresholdMB) MB 的大文件...")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.75))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if filteredLargeFiles.isEmpty {
                ContentUnavailableView("未发现符合条件的大文件", systemImage: "doc.badge.checkmark")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(filteredLargeFiles.enumerated()), id: \.element.id) { idx, file in
                            HStack(spacing: 12) {
                                CircularCheckButton(isChecked: file.isSelected, accent: ProDark.reviewAmber) {
                                    if let i = state.largeFiles.firstIndex(where: { $0.id == file.id }) {
                                        state.largeFiles[i].isSelected.toggle()
                                    }
                                }

                                Image(nsImage: NSWorkspace.shared.icon(forFile: file.path))
                                    .resizable()
                                    .frame(width: 28, height: 28)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(file.name)
                                        .font(.system(size: 13.5, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                    Text(file.path.replacingOccurrences(of: FileManager.default.homeDirectoryForCurrentUser.path, with: "~"))
                                        .font(.caption)
                                        .foregroundStyle(.white.opacity(0.52))
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }

                                Spacer()

                                Text(ByteFmt.relativeDate(file.modifiedDate))
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.52))
                                    .frame(width: 72, alignment: .trailing)

                                Text(ByteFmt.string(file.sizeBytes))
                                    .font(.system(size: 13.5, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(.white)
                                    .frame(width: 82, alignment: .trailing)

                                Button {
                                    state.revealInFinder(file.url)
                                } label: {
                                    Image(systemName: "folder")
                                        .foregroundStyle(.white.opacity(0.68))
                                        .frame(width: 26, height: 26)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(file.isSelected ? Color.white.opacity(0.07) : Color.clear)

                            if idx < filteredLargeFiles.count - 1 {
                                Rectangle()
                                    .fill(Color.white.opacity(0.055))
                                    .frame(height: 0.5)
                                    .padding(.leading, 56)
                            }
                        }
                    }
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(ProDark.cardBg)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(ProDark.hairline, lineWidth: 0.5)
                    )
                    .padding(.horizontal, 22)
                    .padding(.bottom, 16)
                }
            }

            HStack {
                Text("已选 \(selectedLargeFiles.count) 个大文件 · 预计释放 \(ByteFmt.string(selectedLargeBytes))")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(ProDark.textPrimary)
                    .monospacedDigit()
                Spacer()
                Button {
                    showBatchCleanConfirm = true
                } label: {
                    Label("清理选中大文件", systemImage: state.deletionMode.icon)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 7.5)
                        .background(Capsule().fill(state.deletionMode == .permanentDelete ? ProDark.destructiveRed : ProDark.safeGreenFill))
                }
                .buttonStyle(.plain)
                .opacity(selectedLargeFiles.isEmpty || state.isCleaning ? 0.42 : 1.0)
                .disabled(selectedLargeFiles.isEmpty || state.isCleaning)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 11)
            .background(ProDark.dockBg)
            .overlay(alignment: .top) {
                Rectangle().fill(ProDark.hairline).frame(height: 1)
            }
        }
    }
}
