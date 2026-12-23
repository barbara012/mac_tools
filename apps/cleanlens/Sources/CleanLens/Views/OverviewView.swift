import SwiftUI

struct OverviewView: View {
    @EnvironmentObject private var state: AppState
    let onSelectCategory: (JunkCategory?) -> Void

    @State private var showCleanConfirm = false
    @State private var hoveredCategory: JunkCategory? = nil

    private let columns = [
        GridItem(.flexible(), spacing: 14),
        GridItem(.flexible(), spacing: 14),
        GridItem(.flexible(), spacing: 14)
    ]

    private var readyToClean: Bool {
        state.hasScannedJunk && !state.isScanningJunk && !state.selectedJunkItems.isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 16) {
                    // Clean Top Header
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("智能养护")
                                .font(.system(size: 23, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                            Text(state.scanStatusMessage)
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.65))
                                .lineLimit(1)
                        }
                        Spacer()

                        Button {
                            SoundCue.playTick()
                            state.selectedTab = .wechatSpace
                        } label: {
                            Label("微信空间", systemImage: "message.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color(red: 0.30, green: 0.94, blue: 0.66))
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(Color(red: 0.12, green: 0.84, blue: 0.54).opacity(0.16)))
                        }
                        .buttonStyle(.plain)
                        .fixedSize()

                        Button {
                            SoundCue.playTick()
                            state.selectedTab = .spaceLens
                        } label: {
                            Label("空间气泡", systemImage: "circles.hexagongrid.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white.opacity(0.88))
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(Color.white.opacity(0.09)))
                        }
                        .buttonStyle(.plain)
                        .fixedSize()

                        Button {
                            SoundCue.playTick()
                            state.selectedTab = .uninstaller
                        } label: {
                            Label("卸载软件", systemImage: "square.stack.3d.up.slash")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white.opacity(0.88))
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(Color.white.opacity(0.09)))
                        }
                        .buttonStyle(.plain)
                        .fixedSize()
                    }

                    if !state.hasFullDiskAccess {
                        fdaBanner
                    }

                    // Iconic CleanMyMac Luminous Hero Stage
                    heroShowcaseCard

                    // 6 Frosted Glass Category Bento Tiles
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("扫描发现明细")
                                .font(.system(size: 14.5, weight: .bold, design: .rounded))
                                .foregroundStyle(.white.opacity(0.90))
                            Spacer()
                            if !state.junkItems.isEmpty {
                                Button {
                                    onSelectCategory(nil)
                                } label: {
                                    Text("查看全部 \(state.junkItems.count) 项 →")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(Color(red: 0.98, green: 0.56, blue: 0.80))
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        LazyVGrid(columns: columns, spacing: 11) {
                            ForEach(JunkCategory.allCases) { category in
                                categoryGlassTile(category)
                            }
                        }
                    }
                }
                .padding(.horizontal, 26)
                .padding(.top, 22)
                .padding(.bottom, 12)
            }

            // Dedicated Non-Overlapping Bottom CleanMyMac Orb Dock!
            floatingOrbDock
        }
        .alert("确认执行一键清理？", isPresented: $showCleanConfirm) {
            Button("取消", role: .cancel) {}
            Button(state.deletionMode == .permanentDelete ? "彻底删除" : "移至废纸篓", role: .destructive) {
                state.cleanSelectedJunk()
            }
        } message: {
            let modeDesc = state.deletionMode == .moveToTrash
                ? "所有清理项将安全移至「废纸篓」，需要时可在访达中还原；清空废纸篓即可立刻看到硬盘可用空间飙升。"
                : "当前为「彻底删除」模式，文件将永久移除并立刻腾出硬盘空间。"
            Text("即将清理已勾选的 \(state.selectedJunkItems.count) 项（约 \(ByteFmt.string(state.selectedJunkBytes))）。\n\n\(modeDesc)")
        }
    }

    // MARK: - Hero Luminous Prism & Live Storage Gauge

    private var heroShowcaseCard: some View {
        HStack(spacing: 24) {
            // 3D-Lit Glowing Orbital Storage Gauge (Compact so all 6 cards stay visible at 600-660px height!)
            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [Color(red: 0.98, green: 0.30, blue: 0.62).opacity(0.36), .clear],
                            center: .center,
                            startRadius: 10,
                            endRadius: 78
                        )
                    )
                    .frame(width: 150, height: 150)

                Circle()
                    .stroke(Color.white.opacity(0.14), style: StrokeStyle(lineWidth: 1, dash: [4, 6]))
                    .frame(width: 138, height: 138)

                Circle()
                    .stroke(Color.white.opacity(0.12), lineWidth: 12)
                    .frame(width: 120, height: 120)

                Circle()
                    .trim(from: 0, to: state.diskStatus.usedFraction)
                    .stroke(
                        AngularGradient(
                            colors: [
                                Color(red: 0.24, green: 0.90, blue: 0.88),
                                Color(red: 0.98, green: 0.32, blue: 0.64),
                                Color(red: 1.0, green: 0.68, blue: 0.24)
                            ],
                            center: .center
                        ),
                        style: StrokeStyle(lineWidth: 12, lineCap: .round)
                    )
                    .frame(width: 120, height: 120)
                    .rotationEffect(.degrees(-90))
                    .shadow(color: Color(red: 0.98, green: 0.32, blue: 0.64).opacity(0.45), radius: 9)
                    .animation(.spring(response: 0.7, dampingFraction: 0.8), value: state.diskStatus.usedFraction)

                VStack(spacing: 1) {
                    Text("磁盘可用")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.white.opacity(0.65))
                    Text(ByteFmt.compactGB(state.diskStatus.rawFreeBytes))
                        .font(.system(size: 21, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .contentTransition(.numericText())
                    Text("共 \(ByteFmt.compactGB(state.diskStatus.totalBytes))")
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.52))
                }
            }
            .frame(width: 146, height: 146)

            // Right side big luminous numbers
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(state.isScanningJunk ? "正在多核探测可释放空间..." : "可释放空间总览")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color(red: 0.98, green: 0.56, blue: 0.80))

                    Text(ByteFmt.string(state.totalJunkBytes))
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(
                            LinearGradient(
                                colors: [.white, Color(red: 0.92, green: 0.88, blue: 1.0)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .contentTransition(.numericText())
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }

                if state.isScanningJunk {
                    ProgressView(value: state.scanProgressFraction)
                        .tint(Color(red: 0.98, green: 0.36, blue: 0.66))
                        .frame(maxWidth: 320)
                }

                HStack(spacing: 10) {
                    heroStatPill(
                        label: "安全推荐清理",
                        value: ByteFmt.string(state.safeJunkBytes),
                        dotColor: Color(red: 0.24, green: 0.94, blue: 0.72)
                    )
                    heroStatPill(
                        label: "当前已勾选",
                        value: ByteFmt.string(state.selectedJunkBytes),
                        dotColor: Color(red: 0.26, green: 0.80, blue: 1.0)
                    )
                    if state.diskStatus.purgeableBytes > 100 * 1024 * 1024 {
                        heroStatPill(
                            label: "APFS 可清除",
                            value: ByteFmt.string(state.diskStatus.purgeableBytes),
                            dotColor: Color(red: 0.74, green: 0.56, blue: 1.0)
                        )
                    }
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 14)
        .glassCard(cornerRadius: 20, opacity: 0.09)
    }

    private func heroStatPill(label: String, value: String, dotColor: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 6, height: 6)
                    .shadow(color: dotColor.opacity(0.8), radius: 3)
                Text(label)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.68))
            }
            Text(value)
                .font(.system(size: 14.5, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.06)))
    }

    // MARK: - Frosted Glass Category Bento Tiles

    private func categoryGlassTile(_ category: JunkCategory) -> some View {
        let total = state.junkBytes(for: category)
        let selected = state.selectedJunkBytes(for: category)
        let count = state.junkItems.filter { $0.category == category }.count
        let isHovered = (hoveredCategory == category)

        return Button {
            SoundCue.playTick()
            onSelectCategory(category)
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    ZStack {
                        Circle()
                            .fill(category.color.opacity(0.24))
                            .frame(width: 34, height: 34)
                        Image(systemName: category.icon)
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(category.color)
                    }
                    Spacer()
                    Text(ByteFmt.string(total))
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(total > 0 ? .white : .white.opacity(0.42))
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(category.rawValue)
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(category.subtitle)
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.62))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }

                Spacer(minLength: 0)

                HStack {
                    Text("\(count) 项")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.50))
                    Spacer()
                    if selected > 0 {
                        Text("已选 \(ByteFmt.compactGB(selected))")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(category.color)
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
            .glassCard(cornerRadius: 15, highlight: isHovered ? category.color : nil, opacity: isHovered ? 0.12 : 0.065)
            .scaleEffect(isHovered ? 1.02 : 1.0)
            .shadow(color: isHovered ? category.color.opacity(0.25) : .clear, radius: 14, y: 6)
            .animation(.spring(response: 0.25, dampingFraction: 0.72), value: isHovered)
        }
        .buttonStyle(.plain)
        .onHover { inside in
            hoveredCategory = inside ? category : (hoveredCategory == category ? nil : hoveredCategory)
        }
    }

    // MARK: - Dedicated Bottom Circular Orb Dock (Zero Overlap!)

    private var floatingOrbDock: some View {
        HStack {
            if state.hasScannedJunk && !state.isScanningJunk {
                Button {
                    SoundCue.playTick()
                    state.runSmartScan()
                } label: {
                    Label("重新扫描", systemImage: "arrow.clockwise")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.85))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(Color.white.opacity(0.09)))
                }
                .buttonStyle(.plain)
            } else {
                Spacer().frame(width: 96)
            }

            Spacer()

            if state.isScanningJunk {
                CleanOrbButton(
                    title: "扫描中",
                    subtitle: "\(Int(state.scanProgressFraction * 100))%",
                    colors: [Color(red: 0.98, green: 0.32, blue: 0.62), Color(red: 0.56, green: 0.28, blue: 0.98)],
                    isSpinning: true,
                    isDisabled: true,
                    action: {}
                )
            } else if readyToClean {
                CleanOrbButton(
                    title: "清理",
                    subtitle: ByteFmt.compactGB(state.selectedJunkBytes),
                    colors: state.deletionMode == .permanentDelete
                        ? [Color(red: 1.0, green: 0.36, blue: 0.42), Color(red: 0.88, green: 0.16, blue: 0.32)]
                        : [Color(red: 0.12, green: 0.86, blue: 0.66), Color(red: 0.04, green: 0.62, blue: 0.88)],
                    isSpinning: false,
                    isDisabled: state.isCleaning,
                    action: { showCleanConfirm = true }
                )
            } else {
                CleanOrbButton(
                    title: "扫描",
                    subtitle: "智能分析",
                    colors: [Color(red: 0.98, green: 0.32, blue: 0.62), Color(red: 0.56, green: 0.28, blue: 0.98)],
                    isSpinning: false,
                    isDisabled: state.isCleaning,
                    action: { state.runSmartScan() }
                )
            }

            Spacer()

            if state.hasScannedJunk {
                Button {
                    SoundCue.playTick()
                    onSelectCategory(nil)
                } label: {
                    Label("查看明细", systemImage: "list.bullet.rectangle")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.85))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(Color.white.opacity(0.09)))
                }
                .buttonStyle(.plain)
            } else {
                Spacer().frame(width: 96)
            }
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 8)
        .background(Color.black.opacity(0.16))
    }

    private var fdaBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "lock.shield.fill")
                .font(.title3)
                .foregroundStyle(Color(red: 1.0, green: 0.72, blue: 0.26))
            VStack(alignment: .leading, spacing: 2) {
                Text("授予「完全磁盘访问权限」以解锁废纸篓与容器深度扫描")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                Text("在系统设置中勾选 CleanLens 后点「重新扫描」即可查看完整磁盘占用。")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.68))
            }
            Spacer()
            Button {
                state.openFullDiskAccessSettings()
            } label: {
                Text("前往授权")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(Color.orange))
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .glassCard(cornerRadius: 14, highlight: .orange, opacity: 0.14)
    }
}
