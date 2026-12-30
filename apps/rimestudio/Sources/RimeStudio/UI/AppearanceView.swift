import AppKit
import RimeStudioCore
import SwiftUI

struct AppearanceView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var state: RimeStudioState

    @State private var selectedPreviewIndex: Int = 0
    @State private var showCommentsInPreview: Bool = true
    @State private var showAllOfficialPresets: Bool = false
    @State private var editingScheme: SquirrelColorScheme?

    private let sampleCandidates: [(word: String, comment: String)] = [
        ("鼠须管", "shǔ xū guǎn"),
        ("树须", "shù xū"),
        ("舒适感", "shū shì gǎn"),
        ("书序", "shū xù"),
        ("舒心", "shū xīn"),
        ("数据", "shù jù"),
        ("输入法", "shū rù fǎ")
    ]

    private let commonFonts: [String] = [
        "PingFangSC-Regular",
        "PingFangSC-Medium",
        "Hiragino Sans GB",
        "LXGW WenKai",
        "SF Pro",
        "Avenir",
        "Helvetica Neue",
        "Songti SC",
        "Kaiti SC"
    ]

    private let candidateFormats: [(label: String, format: String)] = [
        ("简洁无点（推荐）", "[label] [candidate] [comment]"),
        ("经典带点", "[label]. [candidate] [comment]"),
        ("纯候选无注释", "[label] [candidate]"),
        ("紧凑窄距", "[label]\u{2005}[candidate]\u{2005}[comment]")
    ]

    var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 14) {
                pageHeader
                livePreviewStageCard
                themeGalleryCard
                layoutAndBehaviorCard
                geometryAndTypographyCard
            }
            .padding(.horizontal, 24)
            .padding(.top, 28)
            .padding(.bottom, 24)
        }
        .sheet(item: $editingScheme) { scheme in
            ColorSchemeEditorSheet(
                initialScheme: scheme,
                style: state.squirrelCustom.style,
                onSave: { updated in
                    state.updateCustomScheme(updated)
                    editingScheme = nil
                    state.showToast("已更新自定义配色「\(updated.name)」")
                },
                onCancel: {
                    editingScheme = nil
                }
            )
        }
    }

    // MARK: - Header

    private var pageHeader: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 3) {
                Text("外观与皮肤")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundColor(RimeTheme.textPrimary(colorScheme))
                Text("实时预览鼠须管候选窗，支持浅色 / 暗色双皮肤自动跟随系统切换")
                    .font(.system(size: 12.5))
                    .foregroundColor(RimeTheme.textSecondary(colorScheme))
            }
            Spacer()
        }
    }

    // MARK: - Live WYSIWYG Preview Stage

    private var livePreviewStageCard: some View {
        let previewDark = state.previewAppearanceDark
        let activeScheme = state.activePreviewScheme(dark: previewDark)
        let visibleCount = min(max(state.defaultCustom.pageSize, 3), sampleCandidates.count)

        return VStack(spacing: 0) {
            // Stage toolbar
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(RimeTheme.greenText(colorScheme))
                        .frame(width: 7, height: 7)
                    Text("实时预览 · \(activeScheme.name)")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(RimeTheme.textPrimary(colorScheme))
                }

                Spacer()

                // Light / Dark target switcher
                HStack(spacing: 3) {
                    previewModePill(title: "浅色模式", icon: "sun.max.fill", isDark: false)
                    previewModePill(title: "暗色模式", icon: "moon.fill", isDark: true)
                }
                .padding(2.5)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(RimeTheme.recessed(colorScheme)))

                Button {
                    showCommentsInPreview.toggle()
                } label: {
                    Text(showCommentsInPreview ? "隐藏注释" : "显示注释")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(RimeTheme.textSecondary(colorScheme))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(RimeTheme.recessed(colorScheme)))
                }
                .buttonStyle(.plain)

                Button {
                    if activeScheme.isSystemPreset || activeScheme.isStudioCurated {
                        let cloned = state.duplicateSchemeForEditing(activeScheme, forDark: previewDark)
                        editingScheme = cloned
                    } else {
                        editingScheme = activeScheme
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "eyedropper.halffull")
                            .font(.system(size: 11, weight: .semibold))
                        Text(activeScheme.isSystemPreset || activeScheme.isStudioCurated ? "调色定制" : "编辑此配色")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundColor(RimeTheme.greenText(colorScheme))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        Capsule().fill(RimeTheme.greenText(colorScheme).opacity(colorScheme == .dark ? 0.16 : 0.11))
                    )
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)

            Rectangle()
                .fill(RimeTheme.separator(colorScheme))
                .frame(height: 0.5)

            // Simulated macOS document editor + Squirrel floating candidate bar
            ZStack {
                LinearGradient(
                    colors: previewDark
                        ? [Color(red: 0.08, green: 0.09, blue: 0.11), Color(red: 0.12, green: 0.13, blue: 0.16)]
                        : [Color(red: 0.92, green: 0.93, blue: 0.96), Color(red: 0.96, green: 0.97, blue: 0.99)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                VStack(alignment: .leading, spacing: 10) {
                    // Simulated inline editor text line
                    HStack(spacing: 0) {
                        Text("正在体验鼠须管 ")
                            .font(.system(size: 14))
                            .foregroundColor(previewDark ? Color.white.opacity(0.75) : Color.black.opacity(0.68))

                        if state.squirrelCustom.style.inlinePreedit {
                            Text(state.squirrelCustom.style.inlineCandidate
                                 ? sampleCandidates[min(selectedPreviewIndex, visibleCount - 1)].word
                                 : "shu xu guan")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundColor(previewDark ? .white : .black)
                                .underline(true, color: previewDark ? Color.white.opacity(0.6) : Color.black.opacity(0.5))
                        }

                        Rectangle()
                            .fill(RimeTheme.greenText(previewDark ? .dark : .light))
                            .frame(width: 1.8, height: 16)
                            .padding(.leading, 2)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(previewDark ? Color.white.opacity(0.06) : Color.white.opacity(0.72))
                    )

                    // Live Squirrel Candidate Window Render
                    SquirrelCandidatePreviewBox(
                        scheme: activeScheme,
                        style: state.squirrelCustom.style,
                        candidates: Array(sampleCandidates.prefix(visibleCount)),
                        selectedIndex: min(selectedPreviewIndex, visibleCount - 1),
                        showComments: showCommentsInPreview,
                        onSelect: { idx in
                            selectedPreviewIndex = idx
                        }
                    )
                }
                .padding(.vertical, 22)
                .padding(.horizontal, 24)
            }
            .frame(minHeight: 176)
            .clipShape(RoundedRectangle(cornerRadius: 0))
        }
        .rimeCard(cornerRadius: 14)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func previewModePill(title: String, icon: String, isDark: Bool) -> some View {
        let active = state.previewAppearanceDark == isDark
        return Button {
            withAnimation(.easeOut(duration: 0.14)) {
                state.previewAppearanceDark = isDark
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10.5))
                Text(title)
                    .font(.system(size: 11.5, weight: active ? .semibold : .medium))
            }
            .foregroundColor(active ? RimeTheme.textPrimary(colorScheme) : RimeTheme.textSecondary(colorScheme))
            .padding(.horizontal, 9)
            .padding(.vertical, 4.5)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(active ? RimeTheme.card(colorScheme) : .clear)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Theme Gallery

    private var themeGalleryCard: some View {
        let editingDark = state.previewAppearanceDark
        let selectedID = editingDark ? state.squirrelCustom.style.colorSchemeDark : state.squirrelCustom.style.colorScheme

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(editingDark ? "暗色模式皮肤（color_scheme_dark）" : "浅色模式皮肤（color_scheme）")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(RimeTheme.textPrimary(colorScheme))
                    Text("上方切换「浅色模式 / 暗色模式」可分别为日间和夜间指定不同配色")
                        .font(.system(size: 11.5))
                        .foregroundColor(RimeTheme.textSecondary(colorScheme))
                }
                Spacer()
                Toggle("独立暗色皮肤", isOn: $state.squirrelCustom.style.useSeparateDarkScheme)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .tint(RimeTheme.ctaGreenFill)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(RimeTheme.textSecondary(colorScheme))
            }

            // 1. Curated modern themes + user custom themes
            let featured = state.squirrelCustom.customColorSchemes + SquirrelColorScheme.studioCuratedThemes
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 180, maximum: 260), spacing: 10)], spacing: 10) {
                ForEach(featured) { scheme in
                    ThemeSwatchTile(
                        scheme: scheme,
                        isSelected: selectedID == scheme.id,
                        onSelect: {
                            state.selectScheme(scheme, forDark: editingDark)
                        },
                        onEdit: scheme.isStudioCurated ? nil : {
                            editingScheme = scheme
                        },
                        onDelete: scheme.isStudioCurated ? nil : {
                            state.deleteCustomScheme(id: scheme.id)
                        }
                    )
                }
            }

            // 2. Official Squirrel Built-in Presets (expandable)
            HStack {
                Text("鼠须管官方内置皮肤（\(state.systemColorSchemes.count) 款）")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(RimeTheme.textSecondary(colorScheme))
                Spacer()
                Button {
                    withAnimation(.easeOut(duration: 0.18)) {
                        showAllOfficialPresets.toggle()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(showAllOfficialPresets ? "收起" : "展开全部")
                            .font(.system(size: 11.5, weight: .medium))
                        Image(systemName: showAllOfficialPresets ? "chevron.up" : "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundColor(RimeTheme.textSecondary(colorScheme))
                }
                .buttonStyle(.plain)
            }
            .padding(.top, 4)

            let visibleOfficial = showAllOfficialPresets
                ? state.systemColorSchemes
                : Array(state.systemColorSchemes.prefix(6))
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 180, maximum: 260), spacing: 10)], spacing: 10) {
                ForEach(visibleOfficial) { scheme in
                    ThemeSwatchTile(
                        scheme: scheme,
                        isSelected: selectedID == scheme.id,
                        onSelect: {
                            state.selectScheme(scheme, forDark: editingDark)
                        },
                        onEdit: nil,
                        onDelete: nil
                    )
                }
            }
        }
        .padding(16)
        .rimeCard()
    }

    // MARK: - Layout & Behavior Card

    private var layoutAndBehaviorCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("布局与候选行为")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundColor(RimeTheme.textPrimary(colorScheme))
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 10)

            HStack(spacing: 12) {
                Text("候选栏排列方向")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(RimeTheme.textPrimary(colorScheme))
                Spacer()
                HStack(spacing: 3) {
                    ForEach(CandidateListLayout.allCases) { layout in
                        let active = state.squirrelCustom.style.candidateListLayout == layout
                        Button {
                            state.squirrelCustom.style.candidateListLayout = layout
                        } label: {
                            Text(layout == .linear ? "横排" : "竖排")
                                .font(.system(size: 12, weight: active ? .semibold : .medium))
                                .foregroundColor(active ? RimeTheme.textPrimary(colorScheme) : RimeTheme.textSecondary(colorScheme))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 5)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(active ? RimeTheme.card(colorScheme) : .clear)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(3)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(RimeTheme.recessed(colorScheme)))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)

            dividerLine

            toggleRow(
                title: "行内预编辑（单行紧凑模式）",
                subtitle: "拼音直接显示在光标处，候选栏不重复显示拼音行",
                isOn: $state.squirrelCustom.style.inlinePreedit
            )
            dividerLine
            toggleRow(
                title: "行内嵌入首选词（inline_candidate）",
                subtitle: "光标处实时显示高亮候选词而非原始拼音",
                isOn: $state.squirrelCustom.style.inlineCandidate
            )
            dividerLine
            toggleRow(
                title: "开启毛玻璃半透明（translucency）",
                subtitle: "背景色包含透明度时启用 macOS 原生背景虚化",
                isOn: $state.squirrelCustom.style.translucency
            )
            dividerLine
            toggleRow(
                title: "显示翻页箭头（show_paging）",
                subtitle: "有多页候选词时在末尾显示上/下翻页小箭头",
                isOn: $state.squirrelCustom.style.showPaging
            )
            dividerLine
            toggleRow(
                title: "记忆窗口尺寸防抖动（memorize_size）",
                subtitle: "贴近屏幕边缘时稳定候选栏位置，避免来回跳动",
                isOn: $state.squirrelCustom.style.memorizeSize
            )
            dividerLine
            toggleRow(
                title: "菜单栏显示中/英状态图标",
                subtitle: "Squirrel 1.1+ 原生状态栏指示图标",
                isOn: $state.squirrelCustom.showStatusIcon
            )
        }
        .padding(.bottom, 6)
        .rimeCard()
    }

    // MARK: - Geometry & Typography Card

    private var geometryAndTypographyCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("字体与圆角几何微调")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundColor(RimeTheme.textPrimary(colorScheme))
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 10)

            HStack(spacing: 12) {
                Text("主字体（font_face）")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(RimeTheme.textPrimary(colorScheme))
                Spacer()
                TextField("PingFangSC-Regular", text: $state.squirrelCustom.style.fontFace)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 180)
                Menu {
                    ForEach(commonFonts, id: \.self) { font in
                        Button(font) {
                            state.squirrelCustom.style.fontFace = font
                        }
                    }
                } label: {
                    Text("常用字体")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(RimeTheme.textSecondary(colorScheme))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(RimeTheme.recessed(colorScheme)))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)

            dividerLine

            HStack(spacing: 12) {
                Text("候选词格式（candidate_format）")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(RimeTheme.textPrimary(colorScheme))
                Spacer()
                Menu {
                    ForEach(candidateFormats, id: \.format) { preset in
                        Button(preset.label) {
                            state.squirrelCustom.style.candidateFormat = preset.format
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(candidateFormats.first(where: { $0.format == state.squirrelCustom.style.candidateFormat })?.label ?? "自定义格式")
                            .font(.system(size: 12, weight: .medium))
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 10))
                    }
                    .foregroundColor(RimeTheme.textPrimary(colorScheme))
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5.5)
                    .background(Capsule().fill(RimeTheme.recessed(colorScheme)))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)

            dividerLine
            sliderRow("候选词字号", value: $state.squirrelCustom.style.fontPoint, range: 12...26, unit: "pt")
            dividerLine
            sliderRow("序号字号", value: $state.squirrelCustom.style.labelFontPoint, range: 10...20, unit: "pt")
            dividerLine
            sliderRow("注释字号", value: $state.squirrelCustom.style.commentFontPoint, range: 10...20, unit: "pt")
            dividerLine
            sliderRow("窗口圆角", value: $state.squirrelCustom.style.cornerRadius, range: 0...20, unit: "pt")
            dividerLine
            sliderRow("高亮项圆角", value: $state.squirrelCustom.style.hilitedCornerRadius, range: 0...16, unit: "pt")
            dividerLine
            sliderRow("上下内边距（border_height）", value: $state.squirrelCustom.style.borderHeight, range: -2...16, unit: "pt")
            dividerLine
            sliderRow("左右内边距（border_width）", value: $state.squirrelCustom.style.borderWidth, range: -2...20, unit: "pt")
            dividerLine
            sliderRow("候选间距（line_spacing）", value: $state.squirrelCustom.style.lineSpacing, range: 0...16, unit: "pt")
        }
        .padding(.bottom, 6)
        .rimeCard()
    }

    private var dividerLine: some View {
        Rectangle()
            .fill(RimeTheme.separator(colorScheme))
            .frame(height: 0.5)
            .padding(.leading, 16)
    }

    private func toggleRow(title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(RimeTheme.textPrimary(colorScheme))
                Text(subtitle)
                    .font(.system(size: 11.5))
                    .foregroundColor(RimeTheme.textSecondary(colorScheme))
            }
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(RimeTheme.ctaGreenFill)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
    }

    private func sliderRow(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, unit: String) -> some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(RimeTheme.textPrimary(colorScheme))
            Spacer()
            Slider(value: value, in: range, step: 1)
                .tint(RimeTheme.ctaGreenFill)
                .frame(width: 180)
            Text("\(Int(value.wrappedValue)) \(unit)")
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .foregroundColor(RimeTheme.textSecondary(colorScheme))
                .frame(width: 46, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
    }
}

// MARK: - Live Squirrel Candidate Box Renderer

struct SquirrelCandidatePreviewBox: View {
    let scheme: SquirrelColorScheme
    let style: SquirrelStyleConfig
    let candidates: [(word: String, comment: String)]
    let selectedIndex: Int
    let showComments: Bool
    let onSelect: (Int) -> Void

    private var hasDotAfterLabel: Bool {
        style.candidateFormat.contains("[label].") || style.candidateFormat.contains("%c.")
    }

    private var formatShowsComment: Bool {
        showComments && (style.candidateFormat.contains("[comment]") || style.candidateFormat.contains("%@"))
    }

    var body: some View {
        let padV = max(4, style.borderHeight + 4)
        let padH = max(6, style.borderWidth + 4)
        let radius = max(0, style.cornerRadius)

        VStack(alignment: .leading, spacing: max(4, style.spacing)) {
            if !style.inlinePreedit {
                HStack(spacing: 4) {
                    Text("shu xu")
                        .font(.custom(style.fontFace, size: max(11, style.fontPoint - 1)))
                        .foregroundColor(scheme.hilitedTextColor.swiftUIColor)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill((scheme.hilitedBackColor ?? RimeRGBA(r: 0, g: 0, b: 0, a: 0)).swiftUIColor)
                        )
                    Text("guan")
                        .font(.custom(style.fontFace, size: max(11, style.fontPoint - 1)))
                        .foregroundColor(scheme.textColor.swiftUIColor)
                }
            }

            if style.candidateListLayout == .linear {
                HStack(spacing: max(4, style.lineSpacing)) {
                    ForEach(0..<candidates.count, id: \.self) { idx in
                        candidateChip(index: idx)
                    }
                    if style.showPaging {
                        Text("‹ ›")
                            .font(.system(size: max(10, style.labelFontPoint), weight: .semibold))
                            .foregroundColor((scheme.labelColor ?? scheme.textColor).swiftUIColor.opacity(0.7))
                            .padding(.leading, 4)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: max(2, style.lineSpacing)) {
                    ForEach(0..<candidates.count, id: \.self) { idx in
                        candidateChip(index: idx)
                    }
                }
            }
        }
        .padding(.vertical, padV)
        .padding(.horizontal, padH)
        .background {
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            if style.translucency {
                shape.fill(.ultraThinMaterial)
                    .overlay(shape.fill(scheme.backColor.swiftUIColor.opacity(min(scheme.backColor.a, 0.78))))
            } else {
                shape.fill(scheme.backColor.swiftUIColor)
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(
                    (scheme.borderColor ?? scheme.textColor).swiftUIColor.opacity(scheme.borderColor != nil ? 0.85 : 0.14),
                    lineWidth: 1
                )
        )
        .shadow(
            color: Color.black.opacity(scheme.isDarkRecommended ? 0.45 : 0.14),
            radius: max(10, style.shadowSize + 10),
            y: 4
        )
    }

    private func candidateChip(index: Int) -> some View {
        let item = candidates[index]
        let isHilited = (index == selectedIndex)
        let labelColor = isHilited
            ? (scheme.hilitedCandidateLabelColor ?? scheme.hilitedCandidateTextColor).swiftUIColor
            : (scheme.labelColor ?? scheme.textColor).swiftUIColor
        let textColor = isHilited
            ? scheme.hilitedCandidateTextColor.swiftUIColor
            : scheme.candidateTextColor.swiftUIColor
        let commentColor = isHilited
            ? (scheme.hilitedCommentTextColor ?? scheme.hilitedCandidateTextColor).swiftUIColor.opacity(0.85)
            : (scheme.commentTextColor ?? scheme.textColor).swiftUIColor.opacity(0.75)

        return Button {
            onSelect(index)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(hasDotAfterLabel ? "\(index + 1)." : "\(index + 1)")
                    .font(.system(size: style.labelFontPoint, weight: .medium, design: .rounded).monospacedDigit())
                    .foregroundColor(labelColor)

                Text(item.word)
                    .font(.custom(style.fontFace, size: style.fontPoint))
                    .foregroundColor(textColor)

                if formatShowsComment && index == 0 {
                    Text(item.comment)
                        .font(.system(size: max(10, style.commentFontPoint - 1)))
                        .foregroundColor(commentColor)
                }
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 3.5)
            .background(
                RoundedRectangle(cornerRadius: max(0, style.hilitedCornerRadius), style: .continuous)
                    .fill(isHilited ? scheme.hilitedCandidateBackColor.swiftUIColor : .clear)
            )
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Theme Swatch Card

private struct ThemeSwatchTile: View {
    @Environment(\.colorScheme) private var colorScheme
    let scheme: SquirrelColorScheme
    let isSelected: Bool
    let onSelect: () -> Void
    let onEdit: (() -> Void)?
    let onDelete: (() -> Void)?

    @State private var isHovered = false

    var body: some View {
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 8) {
                // Mini candidate bar swatch
                HStack(spacing: 5) {
                    HStack(spacing: 3) {
                        Text("1")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundColor((scheme.hilitedCandidateLabelColor ?? scheme.hilitedCandidateTextColor).swiftUIColor)
                        Text("鼠须管")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(scheme.hilitedCandidateTextColor.swiftUIColor)
                    }
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(scheme.hilitedCandidateBackColor.swiftUIColor)
                    )

                    Text("2 输入")
                        .font(.system(size: 10.5))
                        .foregroundColor(scheme.candidateTextColor.swiftUIColor)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(scheme.backColor.swiftUIColor)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder((scheme.borderColor ?? scheme.textColor).swiftUIColor.opacity(0.25), lineWidth: 0.75)
                )

                HStack(spacing: 6) {
                    Text(scheme.name)
                        .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                        .foregroundColor(RimeTheme.textPrimary(colorScheme))
                        .lineLimit(1)

                    Spacer(minLength: 0)

                    if let onEdit {
                        Button(action: onEdit) {
                            Image(systemName: "slider.horizontal.3")
                                .font(.system(size: 10.5))
                                .foregroundColor(RimeTheme.textSecondary(colorScheme))
                        }
                        .buttonStyle(.plain)
                        .help("调色编辑")
                    }
                    if let onDelete {
                        Button(action: onDelete) {
                            Image(systemName: "trash")
                                .font(.system(size: 10.5))
                                .foregroundColor(RimeTheme.redText(colorScheme))
                        }
                        .buttonStyle(.plain)
                        .help("删除自定义皮肤")
                    }
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 12.5))
                            .foregroundColor(RimeTheme.greenText(colorScheme))
                    }
                }
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(isSelected
                        ? RimeTheme.greenText(colorScheme).opacity(colorScheme == .dark ? 0.12 : 0.07)
                        : (isHovered ? RimeTheme.hoverFill(colorScheme) : RimeTheme.recessed(colorScheme)))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(
                        isSelected ? RimeTheme.greenText(colorScheme).opacity(0.65) : .clear,
                        lineWidth: 1
                    )
            )
        }
        .buttonStyle(.plain)
        .onHover { hovering in isHovered = hovering }
    }
}

// MARK: - Visual RGB <-> Rime BGR Color Scheme Editor Sheet

private struct ColorSchemeEditorSheet: View {
    @Environment(\.colorScheme) private var colorScheme
    @State var draft: SquirrelColorScheme
    let style: SquirrelStyleConfig
    let onSave: (SquirrelColorScheme) -> Void
    let onCancel: () -> Void

    init(
        initialScheme: SquirrelColorScheme,
        style: SquirrelStyleConfig,
        onSave: @escaping (SquirrelColorScheme) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self._draft = State(initialValue: initialScheme)
        self.style = style
        self.onSave = onSave
        self.onCancel = onCancel
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("自定义配色调色板")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(RimeTheme.textPrimary(colorScheme))
                    Text("直接使用标准取色器，自动无损转换为鼠须管 0xAABBGGRR 倒序色值")
                        .font(.system(size: 11.5))
                        .foregroundColor(RimeTheme.textSecondary(colorScheme))
                }
                Spacer()
            }
            .padding(18)

            // Live mini preview inside editor
            ZStack {
                RimeTheme.recessed(colorScheme)
                SquirrelCandidatePreviewBox(
                    scheme: draft,
                    style: style,
                    candidates: [("鼠须管", "shǔ xū guǎn"), ("配色", "pèi sè"), ("预览", "yù lǎn")],
                    selectedIndex: 0,
                    showComments: true,
                    onSelect: { _ in }
                )
                .padding(.vertical, 16)
            }
            .frame(height: 100)

            ScrollView {
                VStack(spacing: 10) {
                    HStack {
                        Text("皮肤名称")
                            .font(.system(size: 13, weight: .medium))
                        Spacer()
                        TextField("我的自定义配色", text: $draft.name)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 240)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .rimeCard(cornerRadius: 12)

                    VStack(spacing: 0) {
                        colorRow("候选栏背景（back_color）", rgba: $draft.backColor)
                        rowSep
                        optionalColorRow("候选栏边框（border_color）", rgba: $draft.borderColor, fallback: RimeRGBA(hexRGB: 0xD0D4DA))
                        rowSep
                        colorRow("高亮候选背景（hilited_candidate_back_color）", rgba: $draft.hilitedCandidateBackColor)
                        rowSep
                        colorRow("高亮候选文字（hilited_candidate_text_color）", rgba: $draft.hilitedCandidateTextColor)
                        rowSep
                        optionalColorRow("高亮序号颜色（hilited_candidate_label_color）", rgba: $draft.hilitedCandidateLabelColor, fallback: RimeRGBA(hexRGB: 0xE2FBE9))
                        rowSep
                        colorRow("普通候选文字（candidate_text_color）", rgba: $draft.candidateTextColor)
                        rowSep
                        optionalColorRow("普通序号颜色（label_color）", rgba: $draft.labelColor, fallback: RimeRGBA(hexRGB: 0x8E939D))
                        rowSep
                        colorRow("拼音/编码文字（text_color）", rgba: $draft.textColor)
                        rowSep
                        colorRow("高亮拼音文字（hilited_text_color）", rgba: $draft.hilitedTextColor)
                        rowSep
                        optionalColorRow("注释文字颜色（comment_text_color）", rgba: $draft.commentTextColor, fallback: RimeRGBA(hexRGB: 0x8E939D))
                    }
                    .rimeCard(cornerRadius: 12)
                }
                .padding(16)
            }

            HStack {
                Spacer()
                Button("取消", action: onCancel)
                    .buttonStyle(.bordered)
                Button {
                    onSave(draft)
                } label: {
                    Text("保存配色")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 6.5)
                        .background(Capsule().fill(RimeTheme.ctaGreenFill))
                }
                .buttonStyle(.plain)
            }
            .padding(16)
            .background(RimeTheme.card(colorScheme))
        }
        .background(RimeTheme.canvas(colorScheme))
        .frame(width: 520, height: 610)
    }

    private var rowSep: some View {
        Rectangle()
            .fill(RimeTheme.separator(colorScheme))
            .frame(height: 0.5)
            .padding(.leading, 16)
    }

    private func colorRow(_ title: String, rgba: Binding<RimeRGBA>) -> some View {
        let colorBinding = Binding<Color>(
            get: { rgba.wrappedValue.swiftUIColor },
            set: { rgba.wrappedValue = RimeRGBA.fromSwiftUIColor($0) }
        )
        return HStack(spacing: 10) {
            Text(title)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundColor(RimeTheme.textPrimary(colorScheme))
            Spacer()
            Text(RimeColorCodec.toRimeHex(rgba.wrappedValue))
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(RimeTheme.textTertiary(colorScheme))
            ColorPicker("", selection: colorBinding, supportsOpacity: true)
                .labelsHidden()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private func optionalColorRow(_ title: String, rgba: Binding<RimeRGBA?>, fallback: RimeRGBA) -> some View {
        let binding = Binding<RimeRGBA>(
            get: { rgba.wrappedValue ?? fallback },
            set: { rgba.wrappedValue = $0 }
        )
        return colorRow(title, rgba: binding)
    }
}
