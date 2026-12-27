import AppKit
import SwiftUI

/// Transparent pre-execution confirmation sheet showing the exact shell command or file path
/// for every item before CleanLens mutates anything on disk.
struct CleanConfirmPreviewSheet: View {
    let title: String
    let items: [JunkItem]
    let mode: DeletionMode
    let onConfirm: () -> Void
    let onCancel: () -> Void

    @State private var copiedAll = false

    private var totalBytes: Int64 {
        items.reduce(0) { $0 + $1.sizeBytes }
    }

    private var hasCautionItems: Bool {
        items.contains { $0.risk == .caution }
    }

    private var hasDirectCommandItems: Bool {
        items.contains {
            $0.actionKind == .runSafeCommand || $0.actionKind == .thinSnapshots || $0.actionKind == .emptyTrash
        }
    }

    private var combinedCommandsText: String {
        items.map { item in
            "# \(item.name) (\(ByteFmt.string(item.sizeBytes)))\n\(item.commandPreview(for: mode))"
        }.joined(separator: "\n\n")
    }

    var body: some View {
        let accent = mode == .permanentDelete ? ProDark.destructiveRed : ProDark.safeGreen

        return VStack(spacing: 0) {
            // Header
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(accent.opacity(0.14))
                        .frame(width: 34, height: 34)
                    Image(systemName: mode == .permanentDelete ? "flame.fill" : "terminal.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(accent)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                        .foregroundStyle(ProDark.textPrimary)
                    Text("共 \(items.count) 项 · 预计释放 \(ByteFmt.string(totalBytes)) · 模式：\(mode.shortLabel)")
                        .font(.caption)
                        .foregroundStyle(ProDark.textSecondary)
                        .monospacedDigit()
                }

                Spacer()

                Text(mode.shortLabel)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(accent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4.5)
                    .background(Capsule().fill(accent.opacity(0.15)))
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 14)

            if hasCautionItems {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(ProDark.reviewAmber)
                    Text("列表中包含「谨慎」项目（如本地 AI 模型或卸载残留），请核对下方实际执行路径与命令。")
                        .font(.caption)
                        .foregroundStyle(ProDark.textPrimary)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8.5)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(ProDark.reviewAmber.opacity(0.12)))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(ProDark.reviewAmber.opacity(0.30), lineWidth: 1))
                .padding(.horizontal, 20)
                .padding(.bottom, 10)
            }

            if mode == .moveToTrash && hasDirectCommandItems {
                HStack(spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .font(.caption)
                        .foregroundStyle(ProDark.textSecondary)
                    Text("提示：原生命令项（如 ollama rm、docker prune、simctl、tmutil 或清空废纸篓）会直接生效，不经过废纸篓。")
                        .font(.caption2)
                        .foregroundStyle(ProDark.textSecondary)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 8)
            }

            // Scrollable Command & Path Preview List
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(items) { item in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 7) {
                                Circle()
                                    .fill(item.risk.color)
                                    .frame(width: 6.5, height: 6.5)
                                Text(item.name)
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(ProDark.textPrimary)
                                    .lineLimit(1)
                                Text(item.risk.rawValue)
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1.5)
                                    .background(Capsule().fill(item.risk.color.opacity(0.16)))
                                    .foregroundStyle(item.risk.color)
                                Spacer()
                                Text(ByteFmt.string(item.sizeBytes))
                                    .font(.system(size: 12, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(ProDark.textPrimary)
                            }

                            Text(item.commandPreview(for: mode))
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(ProDark.textPrimary.opacity(0.86))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 6)
                                .background(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(ProDark.canvasBase)
                                )
                        }
                        .padding(10)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(ProDark.cardElevated)
                        )
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 4)
            }
            .frame(minHeight: 130, maxHeight: 340)

            Rectangle().fill(ProDark.hairline).frame(height: 1)

            // Footer Actions
            HStack(spacing: 10) {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(combinedCommandsText, forType: .string)
                    copiedAll = true
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 1_800_000_000)
                        copiedAll = false
                    }
                } label: {
                    Label(copiedAll ? "已复制全部预览" : "复制命令预览", systemImage: copiedAll ? "checkmark" : "doc.on.doc")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(copiedAll ? ProDark.safeGreen : ProDark.textPrimary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(ProDark.controlFill))
                }
                .buttonStyle(.plain)

                Spacer()

                Button {
                    onCancel()
                } label: {
                    Text("取消")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(ProDark.textPrimary)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 7.5)
                        .background(Capsule().fill(ProDark.controlFill))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)

                Button {
                    onConfirm()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: mode.icon)
                            .font(.system(size: 11.5, weight: .semibold))
                        Text(mode == .permanentDelete ? "确认彻底删除" : "确认执行清理")
                    }
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 7.5)
                    .background(Capsule().fill(mode == .permanentDelete ? ProDark.destructiveRed : ProDark.safeGreenFill))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 13)
            .background(ProDark.dockBg)
        }
        .frame(width: 580)
        .background(ProDark.cardBg)
        .preferredColorScheme(.dark)
    }
}
