import SwiftUI

struct OverviewView: View {
    @EnvironmentObject private var state: AppState
    let onSelectCategory: (JunkCategory?) -> Void

    @State private var showCleanConfirm = false
    @State private var hoveredCategory: JunkCategory? = nil

    // Clean 2-column grid so every Chinese category name displays in full with zero truncation!
    private let columns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    private var readyToClean: Bool {
        state.hasScannedJunk && !state.isScanningJunk && !state.selectedJunkItems.isEmpty
    }

    private var otherUsedDiskBytes: Int64 {
        let accounted = state.safeJunkBytes + state.reviewJunkBytes + state.reportOnlyJunkBytes
        return max(0, state.diskStatus.usedBytes - accounted)
    }

    private var maxCategoryBytes: Int64 {
        let maxVal = JunkCategory.allCases.map { state.junkBytes(for: $0) }.max() ?? 0
        return max(1, maxVal)
    }

    private var orderedCategories: [JunkCategory] {
        JunkCategory.allCases.sorted { lhs, rhs in
            let lBytes = state.junkBytes(for: lhs)
            let rBytes = state.junkBytes(for: rhs)
            if lBytes != rBytes { return lBytes > rBytes }
            return lhs.rawValue < rhs.rawValue
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 16) {
                    // Clean Minimal Header (zero redundant bordered pills!)
                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("智能总览")
                                .font(.system(size: 21, weight: .bold, design: .rounded))
                                .foregroundStyle(ProDark.textPrimary)
                            Text(state.scanStatusMessage)
                                .font(.caption)
                                .foregroundStyle(ProDark.textSecondary)
                                .lineLimit(1)
                        }

                        Spacer()

                        Button {
                            SoundCue.playTick()
                            onSelectCategory(nil)
                        } label: {
                            Text("全部 \(state.junkItems.count) 项")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(ProDark.textSecondary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5.5)
                                .background(Capsule().fill(ProDark.controlFill))
                        }
                        .buttonStyle(.plain)
                        .opacity(state.junkItems.isEmpty ? 0 : 1)

                        Button {
                            SoundCue.playTick()
                            state.runSmartScan()
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(ProDark.textPrimary)
                                .frame(width: 28, height: 28)
                                .background(Circle().fill(ProDark.controlFill))
                        }
                        .buttonStyle(.plain)
                        .disabled(state.isScanningJunk || state.isCleaning)
                        .help("重新扫描")
                    }

                    if !state.hasFullDiskAccess {
                        fdaBanner
                    }

                    // Sculpted Segmented Storage Hero Card
                    heroShowcaseCard

                    // 2x4 Breathable Category Cards (zero title truncation, full semantic bars!)
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("分类拆解（按占用排序）")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(ProDark.textSecondary)
                            Spacer()
                            HStack(spacing: 12) {
                                miniLegendDot(ProDark.safeGreen, "安全")
                                miniLegendDot(ProDark.reviewAmber, "需确认")
                                miniLegendDot(ProDark.manualGray, "仅透视")
                            }
                        }

                        LazyVGrid(columns: columns, spacing: 10) {
                            ForEach(orderedCategories) { category in
                                categoryCard(category)
                            }
                        }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 22)
                .padding(.bottom, 18)
            }

            bottomActionDock
        }
        .sheet(isPresented: $showCleanConfirm) {
            CleanConfirmPreviewSheet(
                title: "确认执行一键清理",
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
    }

    private func miniLegendDot(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(text)
                .font(.system(size: 10.5))
                .foregroundStyle(ProDark.textTertiary)
        }
    }

    // MARK: - Hero Segmented Donut + Tabular Legend Card

    private var heroShowcaseCard: some View {
        VStack(spacing: 16) {
            HStack(alignment: .center, spacing: 28) {
                SegmentedStorageRing(
                    safeBytes: state.safeJunkBytes,
                    reviewBytes: state.reviewJunkBytes,
                    manualBytes: state.reportOnlyJunkBytes,
                    otherUsedBytes: otherUsedDiskBytes,
                    freeBytes: state.diskStatus.rawFreeBytes,
                    isScanning: state.isScanningJunk,
                    scanProgress: state.scanProgressFraction
                )

                VStack(alignment: .leading, spacing: 13) {
                    // Borderless Tonal Quick Controls (exact calm look!)
                    HStack(spacing: 10) {
                        Button {
                            SoundCue.playTick()
                            state.selectSafeOnly()
                        } label: {
                            Text("勾选安全项")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(ProDark.textPrimary)
                                .padding(.horizontal, 13)
                                .padding(.vertical, 6)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(ProDark.controlFill)
                                )
                        }
                        .buttonStyle(.plain)
                        .disabled(state.isScanningJunk || state.safeJunkBytes == 0)

                        Button {
                            SoundCue.playTick()
                            onSelectCategory(nil)
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "target")
                                    .font(.caption)
                                Text("已勾选 \(ByteFmt.compactGB(state.selectedJunkBytes))")
                                    .font(.system(size: 12, weight: .medium))
                                    .monospacedDigit()
                            }
                            .foregroundStyle(ProDark.textSecondary)
                        }
                        .buttonStyle(.plain)

                        Spacer()
                    }

                    // Crisp 5-Row Tabular Legend
                    VStack(spacing: 7.5) {
                        legendRow(
                            color: ProDark.safeGreen,
                            outlined: false,
                            label: "安全可立即清理",
                            sublabel: nil,
                            value: ByteFmt.string(state.safeJunkBytes),
                            emphasized: true
                        )
                        legendRow(
                            color: ProDark.reviewAmber,
                            outlined: false,
                            label: "开发与谨慎项（需确认）",
                            sublabel: nil,
                            value: ByteFmt.string(state.reviewJunkBytes),
                            emphasized: false
                        )
                        legendRow(
                            color: ProDark.manualGray,
                            outlined: false,
                            label: "只读系统透视（备份 / VM / 镜像）",
                            sublabel: nil,
                            value: ByteFmt.string(state.reportOnlyJunkBytes),
                            emphasized: false
                        )
                        legendRow(
                            color: ProDark.otherSlate,
                            outlined: false,
                            label: "其他系统与个人文件",
                            sublabel: nil,
                            value: ByteFmt.string(otherUsedDiskBytes),
                            emphasized: false
                        )
                        legendRow(
                            color: ProDark.textSecondary,
                            outlined: true,
                            label: "磁盘当前可用",
                            sublabel: state.diskStatus.purgeableBytes > 50 * 1024 * 1024
                                ? "含 \(ByteFmt.string(state.diskStatus.purgeableBytes)) APFS 可清除空间"
                                : nil,
                            value: ByteFmt.string(state.diskStatus.rawFreeBytes),
                            emphasized: false
                        )
                    }
                }
                .frame(maxWidth: .infinity)
            }

            // Clean borderless footnote (zero inner divider line!)
            HStack(spacing: 7) {
                Text("共识别 \(ByteFmt.string(state.totalScannedJunkBytes))")
                    .foregroundStyle(ProDark.textSecondary)
                Text("·").foregroundStyle(ProDark.textTertiary)
                Text("可清理 \(ByteFmt.string(state.cleanableJunkBytes))")
                    .foregroundStyle(ProDark.textSecondary)
                Text("·").foregroundStyle(ProDark.textTertiary)
                Text("总容量 \(ByteFmt.compactGB(state.diskStatus.totalBytes))")
                    .foregroundStyle(ProDark.textTertiary)

                Spacer()

                if state.totalHistoryReclaimedBytes > 0 {
                    Text("累计已释放 \(ByteFmt.string(state.totalHistoryReclaimedBytes))")
                        .foregroundStyle(ProDark.safeGreen.opacity(0.88))
                }
            }
            .font(.caption.weight(.medium))
            .monospacedDigit()
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 18)
        .background(
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(ProDark.cardBg)

                // Whisper-subtle ambient emerald wash behind the ring
                RadialGradient(
                    colors: [ProDark.safeGreen.opacity(0.10), ProDark.safeGreen.opacity(0.025), .clear],
                    center: .topLeading,
                    startRadius: 14,
                    endRadius: 260
                )
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(ProDark.hairline, lineWidth: 0.5)
        )
    }

    private func legendRow(
        color: Color,
        outlined: Bool,
        label: String,
        sublabel: String?,
        value: String,
        emphasized: Bool
    ) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Group {
                if outlined {
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .strokeBorder(color, lineWidth: 1.2)
                } else {
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(color)
                }
            }
            .frame(width: 9, height: 9)
            .offset(y: 0.5)

            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.system(size: 12.5, weight: emphasized ? .medium : .regular))
                    .foregroundStyle(emphasized ? ProDark.textPrimary : ProDark.textSecondary)
                    .lineLimit(1)
                if let sub = sublabel {
                    Text(sub)
                        .font(.system(size: 11))
                        .foregroundStyle(ProDark.textTertiary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            Text(value)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(emphasized && state.safeJunkBytes > 0 ? ProDark.textPrimary : ProDark.textPrimary.opacity(0.86))
        }
    }

    // MARK: - Wide Borderless-Icon Category Card (Zero Truncation!)

    private func categoryCard(_ category: JunkCategory) -> some View {
        let total = state.junkBytes(for: category)
        let selected = state.selectedJunkBytes(for: category)
        let count = state.junkItems.filter { $0.category == category }.count
        let breakdown = state.riskBreakdown(for: category)
        let isHovered = (hoveredCategory == category)

        return Button {
            SoundCue.playTick()
            onSelectCategory(category)
        } label: {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 10) {
                    // Bare crisp icon inside soft tonal tile (NO nested border box!)
                    Image(systemName: category.icon)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(total > 0 ? ProDark.textPrimary.opacity(0.88) : ProDark.textTertiary)
                        .frame(width: 28, height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Color.white.opacity(0.055))
                        )

                    Text(category.rawValue)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(total > 0 ? ProDark.textPrimary : ProDark.textSecondary)
                        .lineLimit(1)

                    Spacer(minLength: 6)

                    Text(ByteFmt.string(total))
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(total > 0 ? ProDark.textPrimary : ProDark.textTertiary)
                }

                // Wide semantic bar with perceptual length + exact Safe/Review/Manual split
                SemanticSplitBar(
                    safeBytes: breakdown.safe,
                    reviewBytes: breakdown.review,
                    manualBytes: breakdown.manual,
                    referenceBytes: maxCategoryBytes,
                    height: 5.5
                )

                HStack {
                    Text("\(count) 项")
                        .font(.caption2)
                        .foregroundStyle(ProDark.textTertiary)
                    Spacer()
                    if selected > 0 {
                        Text("已选 \(ByteFmt.compactGB(selected))")
                            .font(.caption2.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(ProDark.safeGreen)
                    } else if state.hasReportOnlyItems(in: category) {
                        Text("含只读透视")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(ProDark.manualGray)
                    } else if total > 0 {
                        Text("进入查看")
                            .font(.caption2)
                            .foregroundStyle(ProDark.textTertiary)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isHovered ? ProDark.cardElevated : ProDark.cardBg)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(isHovered ? ProDark.hairlineStrong : ProDark.hairline, lineWidth: 0.5)
            )
            .animation(.easeOut(duration: 0.14), value: isHovered)
        }
        .buttonStyle(.plain)
        .onHover { inside in
            hoveredCategory = inside ? category : (hoveredCategory == category ? nil : hoveredCategory)
        }
    }

    // MARK: - Restrained Bottom Action Dock

    private var bottomActionDock: some View {
        HStack(spacing: 14) {
            HStack(spacing: 8) {
                Circle()
                    .fill(state.selectedJunkItems.isEmpty ? ProDark.otherSlate : ProDark.safeGreen)
                    .frame(width: 6.5, height: 6.5)
                if state.isScanningJunk {
                    Text("正在扫描中（\(Int(state.scanProgressFraction * 100))%）...")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(ProDark.textSecondary)
                } else {
                    Text("已勾选 \(state.selectedJunkItems.count) 项 · 预计释放 \(ByteFmt.string(state.selectedJunkBytes))")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(ProDark.textSecondary)
                        .monospacedDigit()
                }
            }

            Spacer()

            // Borderless Segmented Mode Switch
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

            if readyToClean {
                Button {
                    SoundCue.playTick()
                    showCleanConfirm = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: state.deletionMode.icon)
                            .font(.system(size: 11.5, weight: .semibold))
                        Text(state.deletionMode == .permanentDelete ? "彻底清理" : "立即清理")
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 7)
                    .background(
                        Capsule().fill(
                            state.deletionMode == .permanentDelete ? ProDark.destructiveRed : ProDark.safeGreenFill
                        )
                    )
                }
                .buttonStyle(.plain)
                .disabled(state.isCleaning)
            } else {
                Button {
                    SoundCue.playTick()
                    state.runSmartScan()
                } label: {
                    HStack(spacing: 6) {
                        if state.isScanningJunk {
                            ProgressView().controlSize(.mini).tint(.white)
                        } else {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        Text(state.isScanningJunk ? "扫描中..." : "开始扫描")
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(ProDark.safeGreenFill))
                    .opacity(state.isScanningJunk ? 0.65 : 1.0)
                }
                .buttonStyle(.plain)
                .disabled(state.isScanningJunk || state.isCleaning)
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 10)
        .background(ProDark.dockBg)
        .overlay(alignment: .top) {
            Rectangle().fill(ProDark.hairline).frame(height: 0.5)
        }
    }

    private var fdaBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "lock.shield.fill")
                .font(.title3)
                .foregroundStyle(ProDark.reviewAmber)
            VStack(alignment: .leading, spacing: 2) {
                Text("授予「完全磁盘访问权限」以解锁废纸篓与容器深度扫描")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(ProDark.textPrimary)
                Text("在系统设置中勾选 CleanLens 后点击重新扫描，即可查看完整系统数据。")
                    .font(.caption)
                    .foregroundStyle(ProDark.textSecondary)
            }
            Spacer()
            Button {
                state.openFullDiskAccessSettings()
            } label: {
                Text("前往授权")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.black.opacity(0.9))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(ProDark.reviewAmber))
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .glassCard(cornerRadius: 12, highlight: ProDark.reviewAmber, opacity: 0.08)
    }
}
