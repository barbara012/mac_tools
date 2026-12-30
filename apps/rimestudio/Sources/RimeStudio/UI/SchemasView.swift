import RimeStudioCore
import SwiftUI

struct SchemasView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var state: RimeStudioState

    var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 14) {
                headerSection
                oneClickRecipesCard
                enabledSchemasCard
                discoveredSchemasCard
            }
            .padding(.horizontal, 24)
            .padding(.top, 28)
            .padding(.bottom, 24)
        }
    }

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("输入方案与词库")
                .font(.system(size: 20, weight: .bold))
                .foregroundColor(RimeTheme.textPrimary(colorScheme))
            Text("管理已启用的输入方案顺序，或一键安装「雾凇拼音」「五笔86·拼音混输」等官方热门配方（无需命令行）")
                .font(.system(size: 12.5))
                .foregroundColor(RimeTheme.textSecondary(colorScheme))
        }
    }

    // MARK: - One-Click Ecosystem Recipes

    private var oneClickRecipesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Recipe 1: Rime-Ice (雾凇拼音)
            recipeRow(
                icon: "sparkles",
                title: "雾凇拼音（iDvel/rime-ice）",
                badge: state.hasRimeIceInstalled ? "已安装" : "拼音首选",
                subtitle: "现代简体全拼 / 双拼配置：超大现代词库、中英混输、Emoji、日期时间与自动纠错，安全合并绝不覆盖个人配置。",
                buttonTitle: state.isInstallingRimeIce
                    ? "正在安装…"
                    : (state.hasRimeIceInstalled ? "更新雾凇词库" : "一键安装并部署"),
                isLoading: state.isInstallingRimeIce,
                isInstalled: state.hasRimeIceInstalled,
                action: { state.installOrUpdateRimeIce() }
            )

            Rectangle()
                .fill(RimeTheme.separator(colorScheme))
                .frame(height: 0.5)

            // Recipe 2: Official Wubi86 + Wubi-Pinyin Mixed Input (rime/rime-wubi + rime-pinyin-simp)
            recipeRow(
                icon: "character.textbox",
                title: "五笔86 · 拼音混输（rime/rime-wubi）",
                badge: state.hasWubiPinyinInstalled ? "已安装" : "五笔混输",
                subtitle: "官方 86 版五笔 + 拼音零切换直接混打，自动补齐简化字拼音依赖与 ` 键拼音反查五笔编码；同时解锁纯 86 五笔（wubi86）与简入繁出。",
                buttonTitle: state.isInstallingWubi
                    ? "正在安装…"
                    : (state.hasWubiPinyinInstalled ? "更新五笔方案" : "一键安装并部署"),
                isLoading: state.isInstallingWubi,
                isInstalled: state.hasWubiPinyinInstalled,
                action: { state.installOrUpdateWubiPinyin() }
            )

            if !state.hasRimeIceInstalled && !state.hasWubiPinyinInstalled {
                HStack(spacing: 10) {
                    Image(systemName: "info.circle.fill")
                        .font(.system(size: 12))
                        .foregroundColor(RimeTheme.amberText(colorScheme))
                    Text("鼠须管默认首选项是繁体「朙月拼音」，如果暂不下载配方，也可以直接把自带的简体拼音设为默认：")
                        .font(.system(size: 12))
                        .foregroundColor(RimeTheme.textSecondary(colorScheme))
                    Spacer()
                    Button {
                        state.enableSimplifiedPinyinFirst()
                    } label: {
                        Text("一键切为内置简体")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(RimeTheme.textPrimary(colorScheme))
                            .padding(.horizontal, 11)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(RimeTheme.recessed(colorScheme)))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(RimeTheme.recessed(colorScheme))
                )
            }

            if !state.recipeLogs.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(state.recipeLogs.enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundColor(RimeTheme.textSecondary(colorScheme))
                            .textSelection(.enabled)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(RimeTheme.recessed(colorScheme))
                )
            }
        }
        .padding(16)
        .rimeCard()
    }

    private func recipeRow(
        icon: String,
        title: String,
        badge: String,
        subtitle: String,
        buttonTitle: String,
        isLoading: Bool,
        isInstalled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(RimeTheme.greenText(colorScheme).opacity(colorScheme == .dark ? 0.16 : 0.11))
                    .frame(width: 42, height: 42)
                Image(systemName: icon)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(RimeTheme.greenText(colorScheme))
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(title)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(RimeTheme.textPrimary(colorScheme))

                    Text(badge)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(RimeTheme.greenText(colorScheme))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(
                            Capsule().fill(RimeTheme.greenText(colorScheme).opacity(colorScheme == .dark ? 0.16 : 0.11))
                        )
                }
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundColor(RimeTheme.textSecondary(colorScheme))
            }

            Spacer(minLength: 8)

            Button(action: action) {
                HStack(spacing: 6) {
                    if isLoading {
                        ProgressView()
                            .controlSize(.small)
                            .scaleEffect(0.75)
                    } else {
                        Image(systemName: isInstalled ? "arrow.triangle.2.circlepath" : "arrow.down.circle.fill")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    Text(buttonTitle)
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundColor(.white)
                .padding(.horizontal, 13)
                .padding(.vertical, 7.5)
                .background(
                    Capsule().fill(
                        state.isInstallingAnyRecipe
                            ? RimeTheme.ctaGreenFill.opacity(0.65)
                            : RimeTheme.ctaGreenFill
                    )
                )
            }
            .buttonStyle(.plain)
            .disabled(state.isInstallingAnyRecipe)
        }
    }

    // MARK: - Enabled Schema List (Ordered)

    private var enabledSchemasCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("当前启用方案（按优先级排序）")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(RimeTheme.textPrimary(colorScheme))
                    Text("排在第一位的是默认首选方案，按 ⌃` 或 F4 可在下列方案间快速切换")
                        .font(.system(size: 11.5))
                        .foregroundColor(RimeTheme.textSecondary(colorScheme))
                }
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 10)

            if state.defaultCustom.enabledSchemas.isEmpty {
                Text("当前未指定 schema_list，将使用鼠须管默认方案列表。请从下方勾选方案。")
                    .font(.system(size: 12.5))
                    .foregroundColor(RimeTheme.textSecondary(colorScheme))
                    .padding(.horizontal, 16)
                    .padding(.bottom, 14)
            } else {
                ForEach(Array(state.defaultCustom.enabledSchemas.enumerated()), id: \.element) { idx, sid in
                    if idx > 0 {
                        Rectangle()
                            .fill(RimeTheme.separator(colorScheme))
                            .frame(height: 0.5)
                            .padding(.leading, 16)
                    }
                    let info = state.schemas.first(where: { $0.schemaID == sid })
                    HStack(spacing: 10) {
                        Text("\(idx + 1)")
                            .font(.system(size: 11.5, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundColor(idx == 0 ? RimeTheme.greenText(colorScheme) : RimeTheme.textTertiary(colorScheme))
                            .frame(width: 22, height: 22)
                            .background(
                                Circle().fill(idx == 0
                                    ? RimeTheme.greenText(colorScheme).opacity(colorScheme == .dark ? 0.16 : 0.12)
                                    : RimeTheme.recessed(colorScheme))
                            )

                        VStack(alignment: .leading, spacing: 1.5) {
                            HStack(spacing: 6) {
                                Text(info?.name ?? sid)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundColor(RimeTheme.textPrimary(colorScheme))
                                if idx == 0 {
                                    Text("默认首选")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundColor(RimeTheme.greenText(colorScheme))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1.5)
                                        .background(
                                            Capsule().fill(RimeTheme.greenText(colorScheme).opacity(colorScheme == .dark ? 0.16 : 0.11))
                                        )
                                }
                            }
                            Text(sid)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundColor(RimeTheme.textTertiary(colorScheme))
                        }

                        Spacer()

                        HStack(spacing: 4) {
                            smallIconBtn("chevron.up", disabled: idx == 0) {
                                state.moveSchema(sid, direction: -1)
                            }
                            smallIconBtn("chevron.down", disabled: idx == state.defaultCustom.enabledSchemas.count - 1) {
                                state.moveSchema(sid, direction: 1)
                            }
                            smallIconBtn("minus.circle", tint: RimeTheme.redText(colorScheme), disabled: state.defaultCustom.enabledSchemas.count <= 1) {
                                state.toggleSchema(sid)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                }
            }
        }
        .padding(.bottom, 6)
        .rimeCard()
    }

    // MARK: - All Discovered Schemas

    private var discoveredSchemasCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("已扫描到的全部方案（\(state.schemas.count) 个）")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(RimeTheme.textPrimary(colorScheme))
                    Text("自动扫描 ~/Library/Rime 与 Squirrel 内置 SharedSupport 目录")
                        .font(.system(size: 11.5))
                        .foregroundColor(RimeTheme.textSecondary(colorScheme))
                }
                Spacer()
                Button {
                    state.schemas = state.manager.discoverSchemas()
                    state.showToast("已重新扫描方案目录（共 \(state.schemas.count) 个）")
                } label: {
                    Text("重新扫描")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(RimeTheme.textSecondary(colorScheme))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(RimeTheme.recessed(colorScheme)))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 10)

            ForEach(Array(state.schemas.enumerated()), id: \.element.id) { idx, schema in
                if idx > 0 {
                    Rectangle()
                        .fill(RimeTheme.separator(colorScheme))
                        .frame(height: 0.5)
                        .padding(.leading, 16)
                }
                let isEnabled = state.defaultCustom.enabledSchemas.contains(schema.schemaID)
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(schema.name)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundColor(RimeTheme.textPrimary(colorScheme))
                            Text(schema.source.rawValue)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundColor(schema.source == .userDirectory
                                    ? RimeTheme.greenText(colorScheme)
                                    : RimeTheme.textSecondary(colorScheme))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(
                                    Capsule().fill(
                                        schema.source == .userDirectory
                                            ? RimeTheme.greenText(colorScheme).opacity(colorScheme == .dark ? 0.16 : 0.10)
                                            : RimeTheme.recessed(colorScheme)
                                    )
                                )
                        }
                        HStack(spacing: 6) {
                            Text(schema.schemaID)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundColor(RimeTheme.textTertiary(colorScheme))
                            if !schema.description.isEmpty {
                                Text("· \(schema.description)")
                                    .font(.system(size: 11))
                                    .foregroundColor(RimeTheme.textSecondary(colorScheme))
                                    .lineLimit(1)
                            }
                        }
                    }

                    Spacer()

                    Button {
                        state.toggleSchema(schema.schemaID)
                    } label: {
                        Text(isEnabled ? "已启用" : "启用")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(isEnabled ? RimeTheme.greenText(colorScheme) : .white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .background(
                                Capsule().fill(
                                    isEnabled
                                        ? RimeTheme.greenText(colorScheme).opacity(colorScheme == .dark ? 0.16 : 0.11)
                                        : RimeTheme.ctaGreenFill
                                )
                            )
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
            }
        }
        .padding(.bottom, 6)
        .rimeCard()
    }

    private func smallIconBtn(_ systemName: String, tint: Color? = nil, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(disabled
                    ? RimeTheme.textTertiary(colorScheme).opacity(0.4)
                    : (tint ?? RimeTheme.textSecondary(colorScheme)))
                .frame(width: 24, height: 24)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }
}
