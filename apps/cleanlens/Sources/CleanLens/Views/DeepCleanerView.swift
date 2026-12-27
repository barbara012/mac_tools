import AppKit
import SwiftUI

struct DeepCleanerView: View {
    @EnvironmentObject private var state: AppState
    @Binding var selectedCategory: JunkCategory?

    @State private var searchText: String = ""
    @State private var onlySelected: Bool = false
    @State private var showCleanConfirm: Bool = false
    @State private var previewingItemID: String? = nil
    @State private var copiedItemID: String? = nil
    @State private var pendingSingleCleanItem: JunkItem? = nil

    private var filteredItems: [JunkItem] {
        state.junkItems.filter { item in
            if let cat = selectedCategory, item.category != cat { return false }
            if onlySelected && !item.isSelected { return false }
            if !searchText.isEmpty {
                let q = searchText.lowercased()
                return item.name.lowercased().contains(q)
                    || item.path.lowercased().contains(q)
                    || item.detail.lowercased().contains(q)
            }
            return true
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            headerControls

            if state.isScanningJunk {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.mini).tint(ProDark.safeGreen)
                    Text(state.scanStatusMessage)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(ProDark.textSecondary)
                    Spacer()
                    ProgressView(value: state.scanProgressFraction)
                        .frame(width: 140)
                        .tint(ProDark.safeGreen)
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 8)
                .background(ProDark.cardBg)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(ProDark.hairline).frame(height: 1)
                }
            }

            if state.isScanningJunk && filteredItems.isEmpty && state.junkItems.isEmpty {
                VStack(spacing: 14) {
                    ProgressView().controlSize(.large).tint(ProDark.safeGreen)
                    Text(state.scanStatusMessage)
                        .font(.subheadline)
                        .foregroundStyle(ProDark.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if filteredItems.isEmpty {
                ContentUnavailableView(
                    state.isScanningJunk ? "当前分类仍在扫描中..." : (state.hasScannedJunk ? "该分类非常整洁" : "尚未执行扫描"),
                    systemImage: state.isScanningJunk ? "hourglass" : "checkmark.seal",
                    description: Text(state.isScanningJunk ? "其他分类结果正在实时汇总，请稍候片刻。" : "尝试切换上方其他分类，或点击「重新扫描」。")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(filteredItems.enumerated()), id: \.element.id) { idx, item in
                            junkCardRow(item)
                            if idx < filteredItems.count - 1 {
                                Rectangle()
                                    .fill(ProDark.hairline)
                                    .frame(height: 0.5)
                                    .padding(.leading, 54)
                                    .padding(.trailing, 16)
                            }
                        }
                    }
                    .background(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .fill(ProDark.cardBg)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .strokeBorder(ProDark.hairline, lineWidth: 0.5)
                    )
                    .padding(.horizontal, 22)
                    .padding(.vertical, 10)
                }
            }

            bottomActionBar
        }
        .sheet(isPresented: $showCleanConfirm) {
            CleanConfirmPreviewSheet(
                title: "确认执行深度清理",
                items: state.selectedJunkItems,
                mode: state.deletionMode,
                onConfirm: {
                    showCleanConfirm = false
                    state.cleanSelectedJunk()
                },
                onCancel: {
                    showCleanConfirm = false
                }
            )
        }
        .sheet(item: $pendingSingleCleanItem) { item in
            CleanConfirmPreviewSheet(
                title: "确认单独清理此项",
                items: [item],
                mode: state.deletionMode,
                onConfirm: {
                    let target = item
                    pendingSingleCleanItem = nil
                    state.cleanSingleJunkItem(target)
                },
                onCancel: {
                    pendingSingleCleanItem = nil
                }
            )
        }
    }

    // MARK: - Top Controls

    private var headerControls: some View {
        VStack(spacing: 12) {
            HStack(spacing: 9) {
                Text("深度清理")
                    .font(.system(size: 21, weight: .bold, design: .rounded))
                    .foregroundStyle(ProDark.textPrimary)

                Spacer()

                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.caption)
                        .foregroundStyle(ProDark.textTertiary)
                    TextField("搜索目录、模型或应用...", text: $searchText)
                        .textFieldStyle(.plain)
                        .font(.subheadline)
                        .foregroundStyle(ProDark.textPrimary)
                        .frame(minWidth: 110, maxWidth: 165)
                    if !searchText.isEmpty {
                        Button { searchText = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(ProDark.textTertiary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(ProDark.controlFill))

                Button {
                    SoundCue.playTick()
                    onlySelected.toggle()
                } label: {
                    Text("已勾选")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(onlySelected ? .white : ProDark.textSecondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(onlySelected ? ProDark.safeGreenFill : ProDark.controlFill))
                }
                .buttonStyle(.plain)

                Menu {
                    Button("仅勾选「安全」项（推荐）") { state.selectSafeOnly() }
                    Button("勾选「安全 + 开发」项") { state.selectSafeAndDev() }
                    Divider()
                    if let cat = selectedCategory {
                        Button("全选当前分类") { state.setCategorySelection(cat, selected: true) }
                        Button("取消勾选当前分类") { state.setCategorySelection(cat, selected: false) }
                        Divider()
                    }
                    Button("全部取消勾选") { state.clearAllJunkSelection() }
                } label: {
                    Label("筛选勾选", systemImage: "checklist")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(ProDark.textPrimary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(ProDark.controlFill))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()

                Button {
                    SoundCue.playTick()
                    state.runSmartScan()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(ProDark.textPrimary)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(ProDark.controlFill))
                }
                .buttonStyle(.plain)
                .disabled(state.isScanningJunk || state.isCleaning)
            }

            // Calm Neutral Category Filter Strip (zero neon rainbow chips!)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    categoryChip(title: "全部", size: state.totalScannedJunkBytes, isSelected: selectedCategory == nil) {
                        selectedCategory = nil
                    }
                    ForEach(JunkCategory.allCases) { cat in
                        categoryChip(
                            title: cat.rawValue,
                            size: state.junkBytes(for: cat),
                            isSelected: selectedCategory == cat
                        ) {
                            selectedCategory = cat
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 22)
        .padding(.bottom, 10)
    }

    private func categoryChip(title: String, size: Int64, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            SoundCue.playTick()
            withAnimation(.easeInOut(duration: 0.16)) {
                action()
            }
        } label: {
            HStack(spacing: 6) {
                Text(title)
                    .font(.caption.weight(isSelected ? .semibold : .medium))
                if size > 0 {
                    Text(ByteFmt.compactGB(size))
                        .font(.caption2.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(isSelected ? ProDark.textPrimary : ProDark.textTertiary)
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(
                Capsule().fill(isSelected ? ProDark.controlActive : Color.white.opacity(0.045))
            )
            .foregroundStyle(isSelected ? ProDark.textPrimary : ProDark.textSecondary)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Crisp Semantic Row

    private func junkCardRow(_ item: JunkItem) -> some View {
        let canRevealInFinder = item.actionKind != .thinSnapshots
            && item.safeCommand != .dockerBuilderPrune
            && item.safeCommand != .dockerImagePrune
            && FileManager.default.fileExists(atPath: item.path)

        return HStack(spacing: 12) {
            if item.isSelectable {
                CircularCheckButton(isChecked: item.isSelected, accent: item.risk.color) {
                    state.toggleJunkSelection(id: item.id)
                }
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                        .fill(ProDark.controlFill)
                        .frame(width: 19, height: 19)
                    Image(systemName: "eye.fill")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(ProDark.manualGray)
                }
                .help("只读透视项：展示 macOS 系统数据实际占用，不执行自动删除")
            }

            Image(nsImage: iconForPath(item.path))
                .resizable()
                .frame(width: 28, height: 28)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    Text(item.name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(ProDark.textPrimary)
                        .lineLimit(1)

                    // Subtle semantic risk pill (Green / Amber / Gray)
                    HStack(spacing: 4) {
                        Circle()
                            .fill(item.risk.color)
                            .frame(width: 5.5, height: 5.5)
                        Text(item.risk.rawValue)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(item.risk.color)
                    }
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(item.risk.color.opacity(0.14)))

                    if item.actionKind == .runSafeCommand || item.actionKind == .thinSnapshots {
                        Text("原生命令")
                            .font(.system(size: 9.5, weight: .medium))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(ProDark.controlFill))
                            .foregroundStyle(ProDark.textSecondary)
                    }

                    Text(item.category.rawValue)
                        .font(.caption2)
                        .foregroundStyle(ProDark.textTertiary)
                }

                Text(item.detail)
                    .font(.caption)
                    .foregroundStyle(ProDark.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer()

            Text(ByteFmt.string(item.sizeBytes))
                .font(.system(size: 13.5, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(item.sizeBytes > 1_000_000_000 ? ProDark.reviewAmber : ProDark.textPrimary)
                .frame(minWidth: 78, alignment: .trailing)

            // Command & Path Preview Popover
            Button {
                SoundCue.playTick()
                previewingItemID = (previewingItemID == item.id) ? nil : item.id
            } label: {
                Image(systemName: "terminal")
                    .font(.caption)
                    .foregroundStyle(previewingItemID == item.id ? ProDark.safeGreen : ProDark.textSecondary)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(previewingItemID == item.id ? ProDark.controlActive : Color.clear))
            }
            .buttonStyle(.plain)
            .help("预览执行命令与路径（支持复制或单项清理）")
            .popover(isPresented: Binding(
                get: { previewingItemID == item.id },
                set: { if !$0 && previewingItemID == item.id { previewingItemID = nil } }
            ), arrowEdge: .trailing) {
                commandPreviewPopover(item, canReveal: canRevealInFinder)
            }

            if canRevealInFinder {
                Button {
                    state.revealInFinder(item.url)
                } label: {
                    Image(systemName: "folder")
                        .font(.caption)
                        .foregroundStyle(ProDark.textSecondary)
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.plain)
                .help("在访达中定位")
            } else {
                Spacer().frame(width: 26)
            }
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 10)
        .background(item.isSelected ? ProDark.cardElevated.opacity(0.65) : Color.clear)
    }

    private func commandPreviewPopover(_ item: JunkItem, canReveal: Bool) -> some View {
        let preview = item.commandPreview(for: state.deletionMode)
        let isCopied = (copiedItemID == item.id)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(item.name)
                    .font(.system(size: 13.5, weight: .bold, design: .rounded))
                    .foregroundStyle(ProDark.textPrimary)
                    .lineLimit(1)
                Spacer()
                Text(ByteFmt.string(item.sizeBytes))
                    .font(.caption.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(item.risk.color)
            }

            Text(item.isSelectable ? "即将执行的操作 / 命令预览：" : "只读系统数据说明（不执行自动删除）：")
                .font(.caption2.weight(.medium))
                .foregroundStyle(ProDark.textSecondary)

            ScrollView {
                Text(preview)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(ProDark.textPrimary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(9)
            }
            .frame(maxHeight: 110)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(ProDark.canvasBase))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(ProDark.hairline, lineWidth: 1))

            HStack(spacing: 8) {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(preview, forType: .string)
                    copiedItemID = item.id
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        if copiedItemID == item.id { copiedItemID = nil }
                    }
                } label: {
                    Label(isCopied ? "已复制" : "复制", systemImage: isCopied ? "checkmark" : "doc.on.doc")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(isCopied ? ProDark.safeGreen : ProDark.textPrimary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5.5)
                        .background(Capsule().fill(ProDark.controlFill))
                }
                .buttonStyle(.plain)

                if canReveal {
                    Button {
                        previewingItemID = nil
                        state.revealInFinder(item.url)
                    } label: {
                        Label("访达定位", systemImage: "folder")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(ProDark.textPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5.5)
                            .background(Capsule().fill(ProDark.controlFill))
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                if item.isSelectable {
                    Button {
                        SoundCue.playTick()
                        previewingItemID = nil
                        pendingSingleCleanItem = item
                    } label: {
                        Label("单独清理", systemImage: state.deletionMode.icon)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(state.deletionMode == .permanentDelete ? .white : .black.opacity(0.9))
                            .padding(.horizontal, 11)
                            .padding(.vertical, 5.5)
                            .background(
                                Capsule().fill(
                                    state.deletionMode == .permanentDelete
                                        ? ProDark.destructiveRed
                                        : ProDark.safeGreen
                                )
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(state.isCleaning)
                }
            }
        }
        .padding(14)
        .frame(width: 390)
        .background(ProDark.cardBg)
        .preferredColorScheme(.dark)
    }

    private static let iconCache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 256
        return cache
    }()

    private func iconForPath(_ path: String) -> NSImage {
        let key = path as NSString
        if let cached = Self.iconCache.object(forKey: key) {
            return cached
        }
        let img = FileManager.default.fileExists(atPath: path)
            ? NSWorkspace.shared.icon(forFile: path)
            : NSWorkspace.shared.icon(for: .folder)
        Self.iconCache.setObject(img, forKey: key)
        return img
    }

    // MARK: - Bottom Action Bar

    private var bottomActionBar: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text("已勾选 \(state.selectedJunkItems.count) 项 · 预计释放 \(ByteFmt.string(state.selectedJunkBytes))")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundStyle(ProDark.textPrimary)
                    .monospacedDigit()
                Text(state.deletionMode == .moveToTrash ? "安全模式：移至废纸篓，随时可还原" : "强力模式：彻底删除并立刻腾出可用容量")
                    .font(.caption2)
                    .foregroundStyle(state.deletionMode == .permanentDelete ? ProDark.destructiveRed : ProDark.textSecondary)
            }

            Spacer()

            HStack(spacing: 2) {
                ForEach(DeletionMode.allCases) { mode in
                    let active = (state.deletionMode == mode)
                    Button {
                        SoundCue.playTick()
                        withAnimation(.easeInOut(duration: 0.15)) {
                            state.deletionMode = mode
                        }
                    } label: {
                        Text(mode.shortLabel)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(active ? (mode == .permanentDelete ? ProDark.destructiveRed : ProDark.textPrimary) : ProDark.textSecondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(
                                Capsule().fill(active ? ProDark.controlActive : Color.clear)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(2.5)
            .background(Capsule().fill(ProDark.controlFill))

            Button {
                SoundCue.playTick()
                showCleanConfirm = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: state.deletionMode.icon)
                        .font(.system(size: 11.5, weight: .semibold))
                    Text("立即清理")
                }
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 18)
                .padding(.vertical, 7.5)
                .background(
                    Capsule().fill(
                        state.deletionMode == .permanentDelete ? ProDark.destructiveRed : ProDark.safeGreenFill
                    )
                )
                .opacity(state.selectedJunkItems.isEmpty || state.isCleaning ? 0.40 : 1.0)
            }
            .buttonStyle(.plain)
            .disabled(state.selectedJunkItems.isEmpty || state.isCleaning)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 10)
        .background(ProDark.dockBg)
        .overlay(alignment: .top) {
            Rectangle().fill(ProDark.hairline).frame(height: 0.5)
        }
    }
}
