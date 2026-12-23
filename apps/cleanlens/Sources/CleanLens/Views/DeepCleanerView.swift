import AppKit
import SwiftUI

struct DeepCleanerView: View {
    @EnvironmentObject private var state: AppState
    @Binding var selectedCategory: JunkCategory?

    @State private var searchText: String = ""
    @State private var onlySelected: Bool = false
    @State private var showCleanConfirm: Bool = false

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

    private var hasCautionSelected: Bool {
        state.selectedJunkItems.contains { $0.risk == .caution }
    }

    var body: some View {
        VStack(spacing: 0) {
            headerControls

            if state.isScanningJunk {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.mini).tint(.cyan)
                    Text(state.scanStatusMessage)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.white.opacity(0.75))
                    Spacer()
                    ProgressView(value: state.scanProgressFraction)
                        .frame(width: 140)
                        .tint(Color(red: 0.14, green: 0.88, blue: 0.78))
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 8)
                .background(Color.white.opacity(0.06))
            }

            if state.isScanningJunk && filteredItems.isEmpty && state.junkItems.isEmpty {
                VStack(spacing: 14) {
                    ProgressView().controlSize(.large).tint(.cyan)
                    Text(state.scanStatusMessage)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.75))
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
                                    .fill(Color.white.opacity(0.055))
                                    .frame(height: 0.5)
                                    .padding(.leading, 56)
                                    .padding(.trailing, 16)
                            }
                        }
                    }
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(Color.black.opacity(0.16))
                    )
                    .padding(.horizontal, 22)
                    .padding(.vertical, 10)
                }
            }

            bottomActionBar
        }
        .alert("确认执行清理？", isPresented: $showCleanConfirm) {
            Button("取消", role: .cancel) {}
            Button(state.deletionMode == .permanentDelete ? "彻底删除" : "移至废纸篓", role: .destructive) {
                state.cleanSelectedJunk()
            }
        } message: {
            var lines = ["将清理 \(state.selectedJunkItems.count) 个项目，预计释放 \(ByteFmt.string(state.selectedJunkBytes))。"]
            if hasCautionSelected {
                lines.append("注意：勾选列表中包含「谨慎」级别项目（如本地模型、Android SDK 或卸载残留），建议先点击右侧文件夹图标核实。")
            }
            if state.deletionMode == .permanentDelete {
                lines.append("当前为「彻底删除」模式，文件将永久移除以立刻释放磁盘空间。")
            } else {
                lines.append("当前为「移至废纸篓」模式，可在访达废纸篓中还原。")
            }
            return Text(lines.joined(separator: "\n\n"))
        }
    }

    // MARK: - Top Controls

    private var headerControls: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                Text("深度清理")
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)

                Spacer()

                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.55))
                    TextField("搜索目录或应用...", text: $searchText)
                        .textFieldStyle(.plain)
                        .font(.subheadline)
                        .foregroundStyle(.white)
                        .frame(minWidth: 100, maxWidth: 150)
                    if !searchText.isEmpty {
                        Button { searchText = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.white.opacity(0.55))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 6.5)
                .background(Capsule().fill(Color.white.opacity(0.08)))

                Button {
                    SoundCue.playTick()
                    onlySelected.toggle()
                } label: {
                    Text("已勾选")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(onlySelected ? 1.0 : 0.72))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(onlySelected ? Color(red: 0.10, green: 0.80, blue: 0.72) : Color.white.opacity(0.09)))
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
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(Color.white.opacity(0.11)))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()

                Button {
                    SoundCue.playTick()
                    state.runSmartScan()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(Color.white.opacity(0.11)))
                }
                .buttonStyle(.plain)
                .disabled(state.isScanningJunk || state.isCleaning)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    categoryChip(title: "全部", size: state.totalJunkBytes, color: Color(red: 0.10, green: 0.84, blue: 0.78), isSelected: selectedCategory == nil) {
                        selectedCategory = nil
                    }
                    ForEach(JunkCategory.allCases) { cat in
                        categoryChip(
                            title: cat.rawValue,
                            size: state.junkBytes(for: cat),
                            color: cat.color,
                            isSelected: selectedCategory == cat
                        ) {
                            selectedCategory = cat
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 24)
        .padding(.bottom, 12)
    }

    private func categoryChip(title: String, size: Int64, color: Color, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            SoundCue.playTick()
            withAnimation(.spring(response: 0.25, dampingFraction: 0.78)) {
                action()
            }
        } label: {
            HStack(spacing: 6) {
                Text(title)
                    .font(.caption.weight(.semibold))
                if size > 0 {
                    Text(ByteFmt.compactGB(size))
                        .font(.caption2.weight(.bold))
                        .monospacedDigit()
                        .opacity(isSelected ? 0.95 : 0.65)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6.5)
            .background(
                Capsule()
                    .fill(isSelected ? color : Color.white.opacity(0.07))
                    .shadow(color: isSelected ? color.opacity(0.38) : .clear, radius: 8, y: 2)
            )
            .foregroundStyle(.white.opacity(isSelected ? 1.0 : 0.76))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Frosted Glass Card Row

    private func junkCardRow(_ item: JunkItem) -> some View {
        HStack(spacing: 12) {
            CircularCheckButton(isChecked: item.isSelected, accent: item.category.color) {
                state.toggleJunkSelection(id: item.id)
            }

            Image(nsImage: iconForPath(item.path))
                .resizable()
                .frame(width: 30, height: 30)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    Text(item.name)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)

                    Text(item.risk.rawValue)
                        .font(.system(size: 10, weight: .bold))
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(item.risk.color.opacity(0.24)))
                        .foregroundStyle(item.risk.color)

                    Text(item.category.rawValue)
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.48))
                }

                Text(item.detail)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.60))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer()

            Text(ByteFmt.string(item.sizeBytes))
                .font(.system(size: 14, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(item.sizeBytes > 1_000_000_000 ? Color(red: 1.0, green: 0.72, blue: 0.28) : .white)
                .frame(minWidth: 78, alignment: .trailing)

            if item.actionKind != .thinSnapshots {
                Button {
                    state.revealInFinder(item.url)
                } label: {
                    Image(systemName: "folder")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.65))
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.plain)
                .help("在访达中定位")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(item.isSelected ? Color.white.opacity(0.06) : Color.clear)
    }

    private func iconForPath(_ path: String) -> NSImage {
        if FileManager.default.fileExists(atPath: path) {
            return NSWorkspace.shared.icon(forFile: path)
        }
        return NSWorkspace.shared.icon(for: .folder)
    }

    // MARK: - Luminous Bottom Action Bar

    private var bottomActionBar: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text("已勾选 \(state.selectedJunkItems.count) 项 · 预计释放 \(ByteFmt.string(state.selectedJunkBytes))")
                    .font(.system(size: 13.5, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .monospacedDigit()
                Text(state.deletionMode == .moveToTrash ? "安全模式：移至废纸篓，随时可还原" : "强力模式：彻底删除并立刻腾出可用容量")
                    .font(.caption2)
                    .foregroundStyle(state.deletionMode == .permanentDelete ? Color(red: 1.0, green: 0.48, blue: 0.52) : .white.opacity(0.62))
            }

            Spacer()

            HStack(spacing: 4) {
                ForEach(DeletionMode.allCases) { mode in
                    let active = (state.deletionMode == mode)
                    Button {
                        SoundCue.playTick()
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                            state.deletionMode = mode
                        }
                    } label: {
                        Text(mode.shortLabel)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white.opacity(active ? 1.0 : 0.62))
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(
                                Capsule().fill(active ? (mode == .permanentDelete ? Color.red.opacity(0.85) : Color.white.opacity(0.22)) : Color.clear)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(Capsule().fill(Color.white.opacity(0.08)))

            Button {
                SoundCue.playTick()
                showCleanConfirm = true
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: state.deletionMode.icon)
                    Text("立即清理")
                }
                .font(.system(size: 13.5, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .padding(.horizontal, 22)
                .padding(.vertical, 9)
                .background(
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: state.deletionMode == .permanentDelete
                                    ? [Color(red: 1.0, green: 0.34, blue: 0.42), Color(red: 0.86, green: 0.16, blue: 0.28)]
                                    : [Color(red: 0.10, green: 0.86, blue: 0.74), Color(red: 0.08, green: 0.58, blue: 0.94)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .shadow(color: (state.deletionMode == .permanentDelete ? Color.red : Color.cyan).opacity(0.45), radius: 10, y: 4)
                )
                .opacity(state.selectedJunkItems.isEmpty || state.isCleaning ? 0.42 : 1.0)
            }
            .buttonStyle(.plain)
            .disabled(state.selectedJunkItems.isEmpty || state.isCleaning)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(Color.black.opacity(0.28))
    }
}
