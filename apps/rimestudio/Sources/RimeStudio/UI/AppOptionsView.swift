import AppKit
import RimeStudioCore
import SwiftUI

struct AppOptionsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var state: RimeStudioState

    @State private var showingAppPicker = false
    @State private var showSystemDefaults = false

    var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 14) {
                headerSection
                customRulesCard
                systemDefaultsCard
            }
            .padding(.horizontal, 24)
            .padding(.top, 28)
            .padding(.bottom, 24)
        }
        .sheet(isPresented: $showingAppPicker) {
            MacAppRulePickerSheet(
                existingBundleIDs: Set(state.squirrelCustom.appOptions.map(\.bundleID)),
                onAdd: { app in
                    state.upsertAppOption(SquirrelAppOption(
                        bundleID: app.bundleID,
                        asciiMode: true,
                        inlineMode: .inheritGlobal,
                        vimMode: false,
                        isSystemDefault: false
                    ))
                },
                onClose: { showingAppPicker = false }
            )
        }
    }

    private var headerSection: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 3) {
                Text("应用专属规则（app_options）")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundColor(RimeTheme.textPrimary(colorScheme))
                Text("为终端、编辑器或聊天软件单独指定初始英文、行内编辑与 Vim 模式，免查 Bundle ID")
                    .font(.system(size: 12.5))
                    .foregroundColor(RimeTheme.textSecondary(colorScheme))
            }
            Spacer()
            HStack(spacing: 8) {
                Button {
                    state.addDeveloperAppPresets()
                } label: {
                    Text("一键添加开发预设")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(RimeTheme.textPrimary(colorScheme))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(RimeTheme.recessed(colorScheme)))
                }
                .buttonStyle(.plain)

                Button {
                    showingAppPicker = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .bold))
                        Text("添加应用")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(RimeTheme.ctaGreenFill))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var customRulesCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("我的应用规则（\(state.squirrelCustom.appOptions.count) 条）")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundColor(RimeTheme.textPrimary(colorScheme))
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 10)

            if state.squirrelCustom.appOptions.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "app.dashed")
                        .font(.system(size: 28))
                        .foregroundColor(RimeTheme.textTertiary(colorScheme))
                    Text("还没有自定义应用规则")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(RimeTheme.textPrimary(colorScheme))
                    Text("点击右上角「添加应用」或「一键添加开发预设」，即可让终端与 IDE 切入时自动保持英文状态。")
                        .font(.system(size: 12))
                        .foregroundColor(RimeTheme.textSecondary(colorScheme))
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 400)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 28)
            } else {
                ForEach(Array(state.squirrelCustom.appOptions.enumerated()), id: \.element.id) { idx, opt in
                    if idx > 0 {
                        Rectangle()
                            .fill(RimeTheme.separator(colorScheme))
                            .frame(height: 0.5)
                            .padding(.leading, 56)
                    }
                    appOptionRow(index: idx, option: opt)
                }
            }
        }
        .padding(.bottom, 6)
        .rimeCard()
    }

    private func appOptionRow(index: Int, option: SquirrelAppOption) -> some View {
        let resolved = resolveAppMeta(bundleID: option.bundleID)
        return HStack(spacing: 12) {
            Image(nsImage: resolved.icon)
                .resizable()
                .interpolation(.high)
                .frame(width: 30, height: 30)

            VStack(alignment: .leading, spacing: 1.5) {
                Text(resolved.name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(RimeTheme.textPrimary(colorScheme))
                Text(option.bundleID)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(RimeTheme.textTertiary(colorScheme))
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            HStack(spacing: 12) {
                Toggle("默认英文", isOn: Binding(
                    get: { state.squirrelCustom.appOptions[index].asciiMode },
                    set: { state.squirrelCustom.appOptions[index].asciiMode = $0 }
                ))
                .toggleStyle(.switch)
                .controlSize(.mini)
                .tint(RimeTheme.ctaGreenFill)
                .font(.system(size: 11.5))
                .foregroundColor(RimeTheme.textSecondary(colorScheme))

                Picker("", selection: Binding(
                    get: { state.squirrelCustom.appOptions[index].inlineMode },
                    set: { state.squirrelCustom.appOptions[index].inlineMode = $0 }
                )) {
                    ForEach(AppInlineMode.allCases) { m in
                        Text(m.displayName).tag(m)
                    }
                }
                .labelsHidden()
                .frame(width: 108)

                Toggle("Vim", isOn: Binding(
                    get: { state.squirrelCustom.appOptions[index].vimMode },
                    set: { state.squirrelCustom.appOptions[index].vimMode = $0 }
                ))
                .toggleStyle(.switch)
                .controlSize(.mini)
                .tint(RimeTheme.ctaGreenFill)
                .font(.system(size: 11.5))
                .foregroundColor(RimeTheme.textSecondary(colorScheme))

                Button {
                    state.removeAppOption(bundleID: option.bundleID)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 12))
                        .foregroundColor(RimeTheme.redText(colorScheme))
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .help("移除此规则")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
    }

    private var systemDefaultsCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("鼠须管内置系统规则（\(state.systemAppOptions.count) 条只读参考）")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(RimeTheme.textSecondary(colorScheme))
                    Text("内置已包含 Terminal、Xcode、VS Code、Spotlight、Chrome、Telegram 等常见适配")
                        .font(.system(size: 11.5))
                        .foregroundColor(RimeTheme.textTertiary(colorScheme))
                }
                Spacer()
                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        showSystemDefaults.toggle()
                    }
                } label: {
                    Text(showSystemDefaults ? "收起" : "查看内置规则")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(RimeTheme.textSecondary(colorScheme))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(RimeTheme.recessed(colorScheme)))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            if showSystemDefaults {
                ForEach(Array(state.systemAppOptions.enumerated()), id: \.element.id) { idx, opt in
                    Rectangle()
                        .fill(RimeTheme.separator(colorScheme))
                        .frame(height: 0.5)
                        .padding(.leading, 16)

                    let alreadyOverridden = state.squirrelCustom.appOptions.contains(where: { $0.bundleID == opt.bundleID })
                    HStack(spacing: 10) {
                        Text(opt.bundleID)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundColor(RimeTheme.textPrimary(colorScheme))
                        Spacer()
                        HStack(spacing: 6) {
                            if opt.asciiMode { tagPill("默认英文") }
                            if opt.inlineMode == .forceInline { tagPill("inline") }
                            if opt.inlineMode == .forceNoInline { tagPill("no_inline") }
                            if opt.vimMode { tagPill("vim_mode") }
                        }
                        if !alreadyOverridden {
                            Button {
                                state.upsertAppOption(opt)
                            } label: {
                                Text("覆盖定制")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundColor(RimeTheme.greenText(colorScheme))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3.5)
                                    .background(
                                        Capsule().fill(RimeTheme.greenText(colorScheme).opacity(colorScheme == .dark ? 0.16 : 0.10))
                                    )
                            }
                            .buttonStyle(.plain)
                        } else {
                            Text("已覆盖")
                                .font(.system(size: 11))
                                .foregroundColor(RimeTheme.textTertiary(colorScheme))
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 7)
                }
            }
        }
        .rimeCard()
    }

    private func tagPill(_ label: String) -> some View {
        Text(label)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundColor(RimeTheme.textSecondary(colorScheme))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(RimeTheme.recessed(colorScheme)))
    }

    private func resolveAppMeta(bundleID: String) -> (name: String, icon: NSImage) {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            let icon = NSWorkspace.shared.icon(forFile: url.path)
            let name = Bundle(url: url)?.localizedInfoDictionary?["CFBundleDisplayName"] as? String
                ?? Bundle(url: url)?.infoDictionary?["CFBundleDisplayName"] as? String
                ?? url.deletingPathExtension().lastPathComponent
            return (name, icon)
        }
        let fallback = NSImage(systemSymbolName: "app.fill", accessibilityDescription: bundleID) ?? NSImage()
        return (bundleID.components(separatedBy: ".").last ?? bundleID, fallback)
    }
}

private struct MacAppRulePickerSheet: View {
    @Environment(\.colorScheme) private var colorScheme
    let existingBundleIDs: Set<String>
    let onAdd: (InstalledMacApp) -> Void
    let onClose: () -> Void

    @State private var apps: [InstalledMacApp] = []
    @State private var isLoading = true
    @State private var searchText = ""

    private var filtered: [InstalledMacApp] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return apps }
        return apps.filter { $0.name.lowercased().contains(q) || $0.bundleID.lowercased().contains(q) }
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text("选择本机应用添加到专属规则")
                    .font(.system(size: 15.5, weight: .bold))
                    .foregroundColor(RimeTheme.textPrimary(colorScheme))
                Spacer()
                Button("完成", action: onClose)
                    .buttonStyle(.bordered)
            }
            .padding(.horizontal, 18)
            .padding(.top, 16)

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundColor(RimeTheme.textSecondary(colorScheme))
                TextField("搜索应用名或 Bundle ID（如 Cursor、Terminal、Chrome…）", text: $searchText)
                    .textFieldStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .rimeCard(cornerRadius: 10)
            .padding(.horizontal, 18)

            Group {
                if isLoading {
                    VStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("正在扫描已安装应用…")
                            .font(.system(size: 12.5))
                            .foregroundColor(RimeTheme.textSecondary(colorScheme))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(filtered.enumerated()), id: \.element.id) { idx, app in
                                if idx > 0 {
                                    Rectangle()
                                        .fill(RimeTheme.separator(colorScheme))
                                        .frame(height: 0.5)
                                        .padding(.leading, 56)
                                }
                                let added = existingBundleIDs.contains(app.bundleID)
                                HStack(spacing: 12) {
                                    Image(nsImage: NSWorkspace.shared.icon(forFile: app.path))
                                        .resizable()
                                        .frame(width: 28, height: 28)
                                    VStack(alignment: .leading, spacing: 1.5) {
                                        HStack(spacing: 6) {
                                            Text(app.name)
                                                .font(.system(size: 13, weight: .medium))
                                                .foregroundColor(RimeTheme.textPrimary(colorScheme))
                                            if app.isRunning {
                                                Text("运行中")
                                                    .font(.system(size: 10, weight: .semibold))
                                                    .foregroundColor(RimeTheme.greenText(colorScheme))
                                                    .padding(.horizontal, 5)
                                                    .padding(.vertical, 1)
                                                    .background(
                                                        Capsule().fill(RimeTheme.greenText(colorScheme).opacity(colorScheme == .dark ? 0.16 : 0.10))
                                                    )
                                            }
                                        }
                                        Text(app.bundleID)
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundColor(RimeTheme.textTertiary(colorScheme))
                                    }
                                    Spacer()
                                    if added {
                                        Text("已添加")
                                            .font(.system(size: 11.5))
                                            .foregroundColor(RimeTheme.textTertiary(colorScheme))
                                    } else {
                                        Button {
                                            onAdd(app)
                                        } label: {
                                            Text("添加")
                                                .font(.system(size: 11.5, weight: .semibold))
                                                .foregroundColor(.white)
                                                .padding(.horizontal, 12)
                                                .padding(.vertical, 4.5)
                                                .background(Capsule().fill(RimeTheme.ctaGreenFill))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                            }
                        }
                    }
                }
            }
            .rimeCard()
            .padding(.horizontal, 18)
            .padding(.bottom, 16)
        }
        .background(RimeTheme.canvas(colorScheme))
        .frame(width: 500, height: 520)
        .onAppear {
            DispatchQueue.global(qos: .userInitiated).async {
                let scanned = SquirrelBridge.scanInstalledApps()
                DispatchQueue.main.async {
                    self.apps = scanned
                    self.isLoading = false
                }
            }
        }
    }
}
