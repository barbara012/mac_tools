import AppKit
import SwiftUI

/// Apple Pro Dark Menu Bar Dashboard (Live Disk + Live RAM + Quick Safe Clean)
struct MenuBarPopoverView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        MenuBarPopoverContent(updater: state.updater, openWindow: openWindow)
    }
}

private struct MenuBarPopoverContent: View {
    @EnvironmentObject private var state: AppState
    @ObservedObject var updater: AppUpdater
    let openWindow: OpenWindowAction

    var body: some View {
        ZStack {
            ProDark.sidebarBg
                .ignoresSafeArea()

            VStack(alignment: .leading, spacing: 11) {
                // Header
                HStack {
                    HStack(spacing: 8) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                .fill(Color.white.opacity(0.06))
                                .frame(width: 24, height: 24)
                            VStack(spacing: 2) {
                                Capsule().fill(ProDark.safeGreen).frame(width: 11, height: 2)
                                Capsule().fill(ProDark.reviewAmber).frame(width: 11, height: 2)
                                Capsule().fill(ProDark.manualGray).frame(width: 11, height: 2)
                            }
                        }
                        Text("CleanLens")
                            .font(.system(size: 14, weight: .bold, design: .rounded))
                            .foregroundStyle(ProDark.textPrimary)
                    }
                    Spacer()
                    Text(state.diskStatus.statusLabel)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(state.diskStatus.healthColor.opacity(0.16)))
                        .foregroundStyle(state.diskStatus.healthColor)
                }

                // Dual Storage + RAM Dashboard Tiles
                HStack(spacing: 9) {
                    // Storage Tile
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 5) {
                            Image(systemName: "internaldrive.fill")
                                .font(.caption)
                                .foregroundStyle(state.diskStatus.healthColor)
                            Text("硬盘可用")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(ProDark.textSecondary)
                        }
                        Text(ByteFmt.compactGB(state.diskStatus.rawFreeBytes))
                            .font(.system(size: 18.5, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(ProDark.textPrimary)
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(ProDark.trackMuted)
                                Capsule()
                                    .fill(state.diskStatus.healthColor)
                                    .frame(width: max(5, geo.size.width * state.diskStatus.usedFraction))
                            }
                        }
                        .frame(height: 4.5)
                        Text(
                            state.diskStatus.purgeableBytes >= 500 * 1024 * 1024
                                ? "含 \(ByteFmt.compactGB(state.diskStatus.purgeableBytes)) 可清除 · 共 \(ByteFmt.compactGB(state.diskStatus.totalBytes))"
                                : "共 \(ByteFmt.compactGB(state.diskStatus.totalBytes))"
                        )
                            .font(.system(size: 9.5))
                            .foregroundStyle(ProDark.textTertiary)
                            .lineLimit(1)
                    }
                    .padding(11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glassCard(cornerRadius: 12, opacity: 0.08)

                    // Live RAM Tile
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 5) {
                            Image(systemName: "memorychip")
                                .font(.caption)
                                .foregroundStyle(state.memoryStatus.pressureColor)
                            Text("内存可用")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(ProDark.textSecondary)
                        }
                        Text(ByteFmt.compactGB(state.memoryStatus.freeBytes))
                            .font(.system(size: 18.5, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(ProDark.textPrimary)
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(ProDark.trackMuted)
                                Capsule()
                                    .fill(state.memoryStatus.pressureColor)
                                    .frame(width: max(5, geo.size.width * state.memoryStatus.usedFraction))
                            }
                        }
                        .frame(height: 4.5)
                        Text("已用 \(Int(state.memoryStatus.usedFraction * 100))% / \(ByteFmt.compactGB(state.memoryStatus.totalBytes))")
                            .font(.system(size: 9.5))
                            .foregroundStyle(ProDark.textTertiary)
                    }
                    .padding(11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glassCard(cornerRadius: 12, opacity: 0.08)
                }

                // Safe Junk Summary Tile
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("安全可立即释放")
                            .font(.caption2)
                            .foregroundStyle(ProDark.textSecondary)
                        Text(state.isScanningJunk ? "多核扫描中..." : (state.hasScannedJunk ? ByteFmt.string(state.safeJunkBytes) : "尚未扫描"))
                            .font(.system(size: 15.5, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(state.safeJunkBytes > 0 ? ProDark.safeGreen : ProDark.textSecondary)
                    }
                    Spacer()
                    Button {
                        SoundCue.playTick()
                        state.runSmartScan()
                    } label: {
                        if state.isScanningJunk {
                            ProgressView().controlSize(.small).tint(ProDark.safeGreen)
                        } else {
                            Label("扫描", systemImage: "arrow.clockwise")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(ProDark.textPrimary)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 5.5)
                                .background(Capsule().fill(ProDark.controlFill))
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(state.isScanningJunk || state.isCleaning)
                }
                .padding(11)
                .glassCard(cornerRadius: 12, opacity: 0.08)

                // Quick Navigation Actions
                VStack(spacing: 7) {
                    Button {
                        SoundCue.playTick()
                        openMainWindow(tab: .overview)
                    } label: {
                        HStack {
                            Image(systemName: "gauge.with.dots.needle.67percent")
                            Text("打开 CleanLens 主界面")
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption2)
                        }
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(ProDark.textPrimary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(ProDark.controlFill))
                    }
                    .buttonStyle(.plain)

                    HStack(spacing: 7) {
                        Button {
                            SoundCue.playTick()
                            openMainWindow(tab: .spaceLens)
                        } label: {
                            Label("空间透镜", systemImage: "circles.hexagongrid.fill")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(ProDark.textPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 7.5)
                                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(ProDark.cardBg))
                        }
                        .buttonStyle(.plain)

                        Button {
                            SoundCue.playTick()
                            openMainWindow(tab: .uninstaller)
                        } label: {
                            Label("应用卸载", systemImage: "square.stack.3d.up.slash")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(ProDark.textPrimary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 7.5)
                                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(ProDark.cardBg))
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
                        .foregroundStyle(ProDark.safeGreen)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(ProDark.safeGreen.opacity(0.12)))
                    }
                    .buttonStyle(.plain)
                    .disabled(state.isScanningJunk || state.isCleaning || (state.hasScannedJunk && state.safeJunkBytes == 0))
                }

                Rectangle().fill(ProDark.hairline).frame(height: 1)

                HStack {
                    Button("刷新监控") {
                        state.refreshDiskStatus()
                    }
                    .buttonStyle(.plain)
                    .font(.caption2)
                    .foregroundStyle(ProDark.textSecondary)

                    Spacer()

                    if let rel = updater.status.availableRelease {
                        Button {
                            SoundCue.playTick()
                            updater.showUpdateSheet = true
                            openMainWindow(tab: .overview)
                        } label: {
                            Text("更新 v\(rel.version)")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(ProDark.safeGreen)
                        }
                        .buttonStyle(.plain)
                    } else {
                        Button("检查更新") {
                            updater.checkForUpdates(manual: true)
                            updater.showUpdateSheet = true
                            openMainWindow(tab: .history)
                        }
                        .buttonStyle(.plain)
                        .font(.caption2)
                        .foregroundStyle(ProDark.textSecondary)
                    }

                    Spacer()

                    Button("退出 CleanLens") {
                        NSApp.terminate(nil)
                    }
                    .buttonStyle(.plain)
                    .font(.caption2)
                    .foregroundStyle(ProDark.destructiveRed.opacity(0.9))
                }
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
