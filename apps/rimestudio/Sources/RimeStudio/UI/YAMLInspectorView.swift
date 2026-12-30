import AppKit
import SwiftUI

private enum InspectedYAMLFile: String, CaseIterable, Identifiable {
    case squirrelCustom = "squirrel.custom.yaml"
    case defaultCustom = "default.custom.yaml"
    case installation = "installation.yaml"

    var id: String { rawValue }
}

struct YAMLInspectorView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var state: RimeStudioState

    @State private var selectedFile: InspectedYAMLFile = .squirrelCustom

    private var currentYAMLText: String {
        switch selectedFile {
        case .squirrelCustom:
            return state.generatedSquirrelCustomYAML
        case .defaultCustom:
            return state.generatedDefaultCustomYAML
        case .installation:
            return state.currentInstallationYAML
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("YAML 实时透视")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundColor(RimeTheme.textPrimary(colorScheme))
                    Text("部署前完全透明预览将写入磁盘的 Rime 配置；未托管的手动 patch 字段会自动原样保留")
                        .font(.system(size: 12.5))
                        .foregroundColor(RimeTheme.textSecondary(colorScheme))
                }
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(currentYAMLText, forType: .string)
                    state.showToast("已复制 \(selectedFile.rawValue) 到剪贴板")
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 11.5, weight: .medium))
                        Text("复制全部")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundColor(RimeTheme.textPrimary(colorScheme))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6.5)
                    .background(Capsule().fill(RimeTheme.recessed(colorScheme)))
                }
                .buttonStyle(.plain)
            }

            // File switcher bar
            HStack(spacing: 4) {
                ForEach(InspectedYAMLFile.allCases) { file in
                    let active = selectedFile == file
                    Button {
                        selectedFile = file
                    } label: {
                        Text(file.rawValue)
                            .font(.system(size: 12, weight: active ? .semibold : .medium, design: .monospaced))
                            .foregroundColor(active ? RimeTheme.textPrimary(colorScheme) : RimeTheme.textSecondary(colorScheme))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(active ? RimeTheme.card(colorScheme) : .clear)
                            )
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }
            .padding(3)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(RimeTheme.recessed(colorScheme)))

            // Code viewer card
            ScrollView([.vertical, .horizontal], showsIndicators: true) {
                let lines = currentYAMLText.components(separatedBy: "\n")
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { idx, line in
                        HStack(alignment: .top, spacing: 12) {
                            Text("\(idx + 1)")
                                .font(.system(size: 11.5, design: .monospaced).monospacedDigit())
                                .foregroundColor(RimeTheme.textTertiary(colorScheme))
                                .frame(width: 30, alignment: .trailing)
                            Text(line.isEmpty ? " " : line)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundColor(colorForYAMLLine(line))
                                .textSelection(.enabled)
                        }
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .rimeCard(cornerRadius: 12)
        }
        .padding(.horizontal, 24)
        .padding(.top, 28)
        .padding(.bottom, 18)
    }

    private func colorForYAMLLine(_ line: String) -> Color {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("#") {
            return RimeTheme.textTertiary(colorScheme)
        }
        if trimmed.hasPrefix("patch:") || trimmed.hasPrefix("preset_color_schemes") || trimmed.hasPrefix("app_options") {
            return RimeTheme.greenText(colorScheme)
        }
        return RimeTheme.textPrimary(colorScheme)
    }
}
