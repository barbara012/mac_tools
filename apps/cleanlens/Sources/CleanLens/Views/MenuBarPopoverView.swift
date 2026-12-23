import AppKit
import SwiftUI

/// CleanMyMac-inspired Dark Glass "Moon Menu" Status Bar Dashboard (Live Disk + Live RAM!)
struct MenuBarPopoverView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.14, green: 0.11, blue: 0.24), Color(red: 0.07, green: 0.08, blue: 0.14)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            VStack(alignment: .leading, spacing: 12) {
                // Header
                HStack {
                    HStack(spacing: 7) {
                        ZStack {
                            Circle()
                                .fill(
                                    LinearGradient(
                                        colors: [Color(red: 0.98, green: 0.32, blue: 0.62), Color(red: 0.56, green: 0.28, blue: 0.98)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .frame(width: 22, height: 22)
                            Image(systemName: "sparkles")
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundStyle(.white)
                        }
                        Text("CleanLens")
                            .font(.system(size: 14, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                    }
                    Spacer()
                    Text(state.diskStatus.statusLabel)
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(state.diskStatus.healthColor.opacity(0.20)))
                        .foregroundStyle(state.diskStatus.healthColor)
                }

                // Dual CleanMyMac Dashboard Tiles: Storage + RAM!
                HStack(spacing: 10) {
                    // Storage Tile
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Image(systemName: "internaldrive.fill")
                                .font(.caption)
                                .foregroundStyle(state.diskStatus.healthColor)
                            Text("硬盘可用")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.white.opacity(0.68))
                        }
                        Text(ByteFmt.compactGB(state.diskStatus.rawFreeBytes))
                            .font(.system(size: 19, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.12))
                                Capsule()
                                    .fill(state.diskStatus.healthColor)
                                    .frame(width: max(5, geo.size.width * state.diskStatus.usedFraction))
                            }
                        }
                        .frame(height: 5)
                        Text("共 \(ByteFmt.compactGB(state.diskStatus.totalBytes))")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.white.opacity(0.50))
                    }
                    .padding(11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glassCard(cornerRadius: 13, opacity: 0.09)

                    // Live RAM Tile
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Image(systemName: "memorychip")
                                .font(.caption)
                                .foregroundStyle(state.memoryStatus.pressureColor)
                            Text("内存可用")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.white.opacity(0.68))
                        }
                        Text(ByteFmt.compactGB(state.memoryStatus.freeBytes))
                            .font(.system(size: 19, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.12))
                                Capsule()
                                    .fill(state.memoryStatus.pressureColor)
                                    .frame(width: max(5, geo.size.width * state.memoryStatus.usedFraction))
                            }
                        }
                        .frame(height: 5)
                        Text("已用 \(Int(state.memoryStatus.usedFraction * 100))% / \(ByteFmt.compactGB(state.memoryStatus.totalBytes))")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.white.opacity(0.50))
                    }
                    .padding(11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glassCard(cornerRadius: 13, opacity: 0.09)
                }

                // Junk Status Tile
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("安全可清理垃圾")
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.62))
                        Text(state.isScanningJunk ? "多核扫描中..." : (state.hasScannedJunk ? ByteFmt.string(state.safeJunkBytes) : "尚未扫描"))
                            .font(.system(size: 15, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(state.safeJunkBytes > 0 ? Color(red: 0.26, green: 0.94, blue: 0.72) : .white.opacity(0.75))
                    }
                    Spacer()
                    Button {
                        SoundCue.playTick()
                        state.runSmartScan()
                    } label: {
                        if state.isScanningJunk {
                            ProgressView().controlSize(.small).tint(.cyan)
                        } else {
                            Label("扫描", systemImage: "arrow.clockwise")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 5.5)
                                .background(Capsule().fill(Color.white.opacity(0.14)))
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(state.isScanningJunk || state.isCleaning)
                }
                .padding(11)
                .glassCard(cornerRadius: 13, opacity: 0.08)

                // Quick Navigation Pills
                VStack(spacing: 7) {
                    Button {
                        SoundCue.playTick()
                        openMainWindow(tab: .overview)
                    } label: {
                        HStack {
                            Image(systemName: "sparkles")
                            Text("打开 CleanLens 主界面")
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption2)
                        }
                        .font(.system(size: 12.5, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 9)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [Color(red: 0.98, green: 0.32, blue: 0.62), Color(red: 0.56, green: 0.28, blue: 0.98)],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                        )
                    }
                    .buttonStyle(.plain)

                    HStack(spacing: 7) {
                        Button {
                            SoundCue.playTick()
                            openMainWindow(tab: .spaceLens)
                        } label: {
                            Label("气泡透镜", systemImage: "circles.hexagongrid.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 7.5)
                                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(0.10)))
                        }
                        .buttonStyle(.plain)

                        Button {
                            SoundCue.playTick()
                            openMainWindow(tab: .uninstaller)
                        } label: {
                            Label("应用卸载", systemImage: "square.stack.3d.up.slash")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 7.5)
                                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(0.10)))
                        }
                        .buttonStyle(.plain)
                    }

                    Button {
                        SoundCue.playTick()
                        state.quickCleanSafeItemsFromMenuBar()
                    } label: {
                        HStack {
                            Image(systemName: state.deletionMode.icon)
                            Text(state.hasScannedJunk ? "一键清理安全项（\(state.deletionMode.shortLabel)）" : "先执行智能扫描")
                            Spacer()
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color(red: 0.30, green: 0.96, blue: 0.76))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.mint.opacity(0.14)))
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.mint.opacity(0.28), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .disabled(state.isScanningJunk || state.isCleaning || (state.hasScannedJunk && state.safeJunkBytes == 0))
                }

                HStack {
                    Button("刷新监控") {
                        state.refreshDiskStatus()
                    }
                    .buttonStyle(.plain)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.55))

                    Spacer()

                    Button("退出 CleanLens") {
                        NSApp.terminate(nil)
                    }
                    .buttonStyle(.plain)
                    .font(.caption2)
                    .foregroundStyle(Color(red: 1.0, green: 0.45, blue: 0.50))
                }
                .padding(.top, 2)
            }
            .padding(14)
        }
        .preferredColorScheme(.dark)
        .frame(width: 326)
        .onAppear {
            state.refreshDiskStatus()
        }
    }

    private func openMainWindow(tab: NavigationTab) {
        state.selectedTab = tab
        let trigger = openWindow
        CleanLensAppDelegate.openMainWindowAction = {
            trigger(id: "main")
        }
        CleanLensAppDelegate.bringMainWindowToFront {
            trigger(id: "main")
        }
    }
}
