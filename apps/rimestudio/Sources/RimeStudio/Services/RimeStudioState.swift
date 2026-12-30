import AppKit
import Foundation
import RimeStudioCore
import SwiftUI

enum RimeNavTab: String, CaseIterable, Identifiable {
    case appearance = "外观与皮肤"
    case schemas = "输入方案"
    case inputKeys = "按键与习惯"
    case appOptions = "应用规则"
    case syncBackup = "同步与备份"
    case yamlInspector = "YAML 透视"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .appearance: return "paintpalette.fill"
        case .schemas: return "character.book.closed.fill"
        case .inputKeys: return "keyboard.fill"
        case .appOptions: return "app.badge.checkmark.fill"
        case .syncBackup: return "arrow.triangle.2.circlepath.circle.fill"
        case .yamlInspector: return "doc.plaintext.fill"
        }
    }
}

struct ToastBanner: Equatable {
    let message: String
    let isError: Bool
}

@MainActor
final class RimeStudioState: ObservableObject {
    static let shared = RimeStudioState()

    let manager = RimeWorkspaceManager()

    @Published var selectedTab: RimeNavTab = .appearance
    @Published var installation = RimeInstallationInfo()
    @Published var systemColorSchemes: [SquirrelColorScheme] = []
    @Published var systemAppOptions: [SquirrelAppOption] = []
    @Published var squirrelCustom = SquirrelCustomConfig()
    @Published var defaultCustom = RimeDefaultConfig()
    @Published var schemas: [RimeSchemaInfo] = []
    @Published var backups: [RimeBackupSnapshot] = []
    @Published var syncDirDraft: String = ""
    @Published var userDirSizeBytes: Int64 = 0
    @Published var userFileCount: Int = 0
    @Published var hasExistingSquirrelCustom: Bool = false
    @Published var hasExistingDefaultCustom: Bool = false

    // Baseline snapshots for accurate dirty detection
    @Published private var savedSquirrelCustom = SquirrelCustomConfig()
    @Published private var savedDefaultCustom = RimeDefaultConfig()
    @Published private var savedSyncDir: String = ""

    // Action states
    @Published var isDeploying: Bool = false
    @Published var isSyncing: Bool = false
    @Published var isInstallingRimeIce: Bool = false
    @Published var isInstallingWubi: Bool = false
    @Published var recipeLogs: [String] = []
    @Published var toast: ToastBanner?
    @Published var previewAppearanceDark: Bool = false

    private var toastDismissTask: Task<Void, Never>?

    private init() {
        reloadFromDisk()
    }

    var allAvailableSchemes: [SquirrelColorScheme] {
        var result: [SquirrelColorScheme] = []
        var seen: Set<String> = []
        // 1. User custom color schemes first
        for s in squirrelCustom.customColorSchemes {
            if seen.insert(s.id).inserted { result.append(s) }
        }
        // 2. RimeStudio curated modern themes
        for s in SquirrelColorScheme.studioCuratedThemes {
            if seen.insert(s.id).inserted { result.append(s) }
        }
        // 3. Official Squirrel SharedSupport presets
        for s in systemColorSchemes {
            if seen.insert(s.id).inserted { result.append(s) }
        }
        return result
    }

    var hasUnsavedChanges: Bool {
        squirrelCustom != savedSquirrelCustom
            || defaultCustom != savedDefaultCustom
            || syncDirDraft != savedSyncDir
    }

    var isInstallingAnyRecipe: Bool {
        isInstallingRimeIce || isInstallingWubi
    }

    var hasRimeIceInstalled: Bool {
        schemas.contains(where: { $0.schemaID == "rime_ice" })
    }

    var hasWubiPinyinInstalled: Bool {
        schemas.contains(where: { $0.schemaID == "wubi_pinyin" })
    }

    func activePreviewScheme(dark: Bool) -> SquirrelColorScheme {
        let targetID = (dark && squirrelCustom.style.useSeparateDarkScheme && !squirrelCustom.style.colorSchemeDark.isEmpty)
            ? squirrelCustom.style.colorSchemeDark
            : squirrelCustom.style.colorScheme
        return allAvailableSchemes.first(where: { $0.id == targetID })
            ?? SquirrelColorScheme.studioCuratedThemes[dark ? 1 : 0]
    }

    // MARK: - Load & Save

    func reloadFromDisk() {
        let snap = manager.loadWorkspace()
        installation = snap.installation
        systemColorSchemes = snap.systemColorSchemes
        systemAppOptions = snap.systemAppOptions
        squirrelCustom = snap.squirrelCustom
        defaultCustom = snap.defaultCustom
        schemas = snap.schemas
        backups = snap.backups
        syncDirDraft = snap.installation.syncDir
        userDirSizeBytes = snap.userDirSizeBytes
        userFileCount = snap.userFileCount
        hasExistingSquirrelCustom = snap.hasExistingSquirrelCustom
        hasExistingDefaultCustom = snap.hasExistingDefaultCustom

        savedSquirrelCustom = snap.squirrelCustom
        savedDefaultCustom = snap.defaultCustom
        savedSyncDir = snap.installation.syncDir
    }

    func discardChanges() {
        squirrelCustom = savedSquirrelCustom
        defaultCustom = savedDefaultCustom
        syncDirDraft = savedSyncDir
        showToast("已撤销未保存的修改")
    }

    func saveOnlyWithoutDeploy(reason: String = "保存配置（尚未安装鼠须管）") {
        let sCfg = squirrelCustom
        let dCfg = defaultCustom
        let schemesSnapshot = allAvailableSchemes
        let syncOverride = (syncDirDraft != savedSyncDir && !syncDirDraft.isEmpty) ? syncDirDraft : nil
        do {
            try manager.saveConfigurations(
                squirrelCustom: sCfg,
                defaultCustom: dCfg,
                allAvailableSchemes: schemesSnapshot,
                syncDirOverride: syncOverride,
                backupReason: reason
            )
            savedSquirrelCustom = sCfg
            savedDefaultCustom = dCfg
            savedSyncDir = syncDirDraft
            hasExistingSquirrelCustom = true
            hasExistingDefaultCustom = true
            backups = manager.listBackups()
            showToast("配置已写入 ~/Library/Rime，安装鼠须管后将自动生效")
        } catch {
            showToast("保存配置失败：\(error.localizedDescription)", isError: true)
        }
    }

    func saveAndDeploy(reason: String = "保存配置并部署") {
        guard !isDeploying else { return }
        isDeploying = true

        let sCfg = squirrelCustom
        let dCfg = defaultCustom
        let schemesSnapshot = allAvailableSchemes
        let syncOverride = (syncDirDraft != savedSyncDir && !syncDirDraft.isEmpty) ? syncDirDraft : nil
        let execURL = manager.squirrelExecutableURL

        Task {
            do {
                try manager.saveConfigurations(
                    squirrelCustom: sCfg,
                    defaultCustom: dCfg,
                    allAvailableSchemes: schemesSnapshot,
                    syncDirOverride: syncOverride,
                    backupReason: reason
                )
                let deployMsg = try await SquirrelBridge.deploy(executableURL: execURL)
                self.savedSquirrelCustom = sCfg
                self.savedDefaultCustom = dCfg
                self.savedSyncDir = self.syncDirDraft
                self.hasExistingSquirrelCustom = true
                self.hasExistingDefaultCustom = true
                self.backups = self.manager.listBackups()
                self.isDeploying = false
                self.showToast("配置已写入并重新部署（\(deployMsg)）")
            } catch {
                self.isDeploying = false
                self.showToast("保存或部署失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    func triggerDeployOnly() {
        guard !isDeploying else { return }
        isDeploying = true
        let execURL = manager.squirrelExecutableURL
        Task {
            do {
                let msg = try await SquirrelBridge.deploy(executableURL: execURL)
                self.isDeploying = false
                self.showToast(msg)
            } catch {
                self.isDeploying = false
                self.showToast("触发部署失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    func triggerSyncUserData() {
        guard !isSyncing else { return }
        isSyncing = true
        let execURL = manager.squirrelExecutableURL
        Task {
            do {
                let msg = try await SquirrelBridge.syncUserData(executableURL: execURL)
                self.isSyncing = false
                self.showToast(msg)
            } catch {
                self.isSyncing = false
                self.showToast("触发同步失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    // MARK: - Appearance & Custom Scheme Actions

    func selectScheme(_ scheme: SquirrelColorScheme, forDark: Bool, applyRecommendedMetrics: Bool = true) {
        if forDark {
            squirrelCustom.style.useSeparateDarkScheme = true
            squirrelCustom.style.colorSchemeDark = scheme.id
        } else {
            squirrelCustom.style.colorScheme = scheme.id
        }
        if applyRecommendedMetrics {
            if let layout = scheme.preferredLayout { squirrelCustom.style.candidateListLayout = layout }
            if let cr = scheme.preferredCornerRadius { squirrelCustom.style.cornerRadius = cr }
            if let hcr = scheme.preferredHilitedCornerRadius { squirrelCustom.style.hilitedCornerRadius = hcr }
            if let bh = scheme.preferredBorderHeight { squirrelCustom.style.borderHeight = bh }
            if let bw = scheme.preferredBorderWidth { squirrelCustom.style.borderWidth = bw }
            if let ff = scheme.preferredFontFace { squirrelCustom.style.fontFace = ff }
            if let fp = scheme.preferredFontPoint { squirrelCustom.style.fontPoint = fp }
            if let lfp = scheme.preferredLabelFontPoint { squirrelCustom.style.labelFontPoint = lfp }
            if let cf = scheme.preferredCandidateFormat { squirrelCustom.style.candidateFormat = cf }
        }
    }

    /// Clones any existing scheme into a user-editable custom scheme and selects it.
    @discardableResult
    func duplicateSchemeForEditing(_ base: SquirrelColorScheme, forDark: Bool) -> SquirrelColorScheme {
        let baseSlug = base.id.replacingOccurrences(of: "custom_", with: "")
        var candidateID = "custom_\(baseSlug)"
        var suffix = 2
        let existingIDs = Set(allAvailableSchemes.map(\.id))
        while existingIDs.contains(candidateID) {
            candidateID = "custom_\(baseSlug)_\(suffix)"
            suffix += 1
        }
        var copy = base
        copy.id = candidateID
        copy.name = "\(base.name)（自定义）"
        copy.author = "Custom"
        copy.isSystemPreset = false
        copy.isStudioCurated = false
        squirrelCustom.customColorSchemes.insert(copy, at: 0)
        selectScheme(copy, forDark: forDark, applyRecommendedMetrics: false)
        return copy
    }

    func updateCustomScheme(_ updated: SquirrelColorScheme) {
        if let idx = squirrelCustom.customColorSchemes.firstIndex(where: { $0.id == updated.id }) {
            squirrelCustom.customColorSchemes[idx] = updated
        } else {
            var editable = updated
            editable.isSystemPreset = false
            editable.isStudioCurated = false
            squirrelCustom.customColorSchemes.insert(editable, at: 0)
        }
    }

    func deleteCustomScheme(id: String) {
        squirrelCustom.customColorSchemes.removeAll { $0.id == id }
        if squirrelCustom.style.colorScheme == id {
            squirrelCustom.style.colorScheme = "rimestudio_wechat_light"
        }
        if squirrelCustom.style.colorSchemeDark == id {
            squirrelCustom.style.colorSchemeDark = "rimestudio_wechat_dark"
        }
    }

    // MARK: - Schema & One-Click Recipe Actions

    func toggleSchema(_ schemaID: String) {
        if let idx = defaultCustom.enabledSchemas.firstIndex(of: schemaID) {
            if defaultCustom.enabledSchemas.count > 1 {
                defaultCustom.enabledSchemas.remove(at: idx)
            } else {
                showToast("至少需要保留一个启用的输入方案", isError: true)
            }
        } else {
            defaultCustom.enabledSchemas.append(schemaID)
        }
    }

    func moveSchema(_ schemaID: String, direction: Int) {
        guard let idx = defaultCustom.enabledSchemas.firstIndex(of: schemaID) else { return }
        let target = idx + direction
        guard target >= 0, target < defaultCustom.enabledSchemas.count else { return }
        let item = defaultCustom.enabledSchemas.remove(at: idx)
        defaultCustom.enabledSchemas.insert(item, at: target)
    }

    func enableSimplifiedPinyinFirst() {
        let simpID = hasRimeIceInstalled ? "rime_ice" : "luna_pinyin_simp"
        defaultCustom.enabledSchemas.removeAll { $0 == simpID }
        defaultCustom.enabledSchemas.insert(simpID, at: 0)
        showToast("已将「\(simpID == "rime_ice" ? "雾凇拼音" : "朙月拼音·简化字")」设为首选方案，点击「保存并重新部署」生效")
    }

    func installOrUpdateRimeIce() {
        guard !isInstallingAnyRecipe else { return }
        isInstallingRimeIce = true
        recipeLogs = ["准备安装 / 更新 雾凇拼音 (iDvel/rime-ice)…"]

        let userDir = manager.userDir
        let execURL = manager.squirrelExecutableURL

        Task {
            do {
                _ = try? manager.createBackup(reason: "安装雾凇拼音前自动备份")
                try await SquirrelBridge.installOrUpdateRimeIce(into: userDir) { line in
                    Task { @MainActor in
                        self.recipeLogs.append(line)
                    }
                }
                self.schemas = self.manager.discoverSchemas()
                if self.schemas.contains(where: { $0.schemaID == "rime_ice" }) {
                    self.defaultCustom.enabledSchemas.removeAll { $0 == "rime_ice" }
                    self.defaultCustom.enabledSchemas.insert("rime_ice", at: 0)
                    if self.defaultCustom.pageSize < 7 {
                        self.defaultCustom.pageSize = 7
                    }
                }
                self.recipeLogs.append("正在写入 default.custom.yaml 与 squirrel.custom.yaml…")
                try manager.saveConfigurations(
                    squirrelCustom: self.squirrelCustom,
                    defaultCustom: self.defaultCustom,
                    allAvailableSchemes: self.allAvailableSchemes,
                    syncDirOverride: nil,
                    backupReason: "雾凇拼音配置落盘"
                )
                if self.installation.isSquirrelInstalled {
                    let msg = try await SquirrelBridge.deploy(executableURL: execURL)
                    self.recipeLogs.append("✅ \(msg)")
                    self.showToast("雾凇拼音已安装并自动部署完成！")
                } else {
                    self.recipeLogs.append("✅ 词库与配置已写入 ~/Library/Rime，安装鼠须管本体后即自动生效。")
                    self.showToast("雾凇拼音已写入配置，安装鼠须管后即可使用")
                }
                self.savedSquirrelCustom = self.squirrelCustom
                self.savedDefaultCustom = self.defaultCustom
                self.backups = self.manager.listBackups()
                self.isInstallingRimeIce = false
            } catch {
                self.recipeLogs.append("❌ \(error.localizedDescription)")
                self.isInstallingRimeIce = false
                self.showToast("雾凇拼音安装失败，请查看下方日志", isError: true)
            }
        }
    }

    func installOrUpdateWubiPinyin() {
        guard !isInstallingAnyRecipe else { return }
        isInstallingWubi = true
        recipeLogs = ["准备安装 / 更新 五笔86 · 拼音混输（rime/rime-wubi + rime-pinyin-simp）…"]

        let userDir = manager.userDir
        let execURL = manager.squirrelExecutableURL

        Task {
            do {
                _ = try? manager.createBackup(reason: "安装五笔拼音混输前自动备份")
                try await SquirrelBridge.installOrUpdateWubiPinyin(into: userDir) { line in
                    Task { @MainActor in
                        self.recipeLogs.append(line)
                    }
                }
                self.schemas = self.manager.discoverSchemas()
                if self.schemas.contains(where: { $0.schemaID == "wubi_pinyin" }) {
                    self.defaultCustom.enabledSchemas.removeAll { $0 == "wubi_pinyin" }
                    self.defaultCustom.enabledSchemas.insert("wubi_pinyin", at: 0)
                }
                self.recipeLogs.append("已将「五笔·拼音 (wubi_pinyin)」置顶到启用方案列表，正在保存配置…")
                try manager.saveConfigurations(
                    squirrelCustom: self.squirrelCustom,
                    defaultCustom: self.defaultCustom,
                    allAvailableSchemes: self.allAvailableSchemes,
                    syncDirOverride: nil,
                    backupReason: "五笔拼音混输配置落盘"
                )
                if self.installation.isSquirrelInstalled {
                    let msg = try await SquirrelBridge.deploy(executableURL: execURL)
                    self.recipeLogs.append("✅ \(msg)（直接混打五笔与拼音，按 ` 键可拼音反查五笔编码）")
                    self.showToast("五笔·拼音混输已安装并自动部署完成！")
                } else {
                    self.recipeLogs.append("✅ 五笔方案与依赖已写入 ~/Library/Rime，安装鼠须管后即自动生效。")
                    self.showToast("五笔·拼音混输已写入配置，安装鼠须管后即可使用")
                }
                self.savedSquirrelCustom = self.squirrelCustom
                self.savedDefaultCustom = self.defaultCustom
                self.backups = self.manager.listBackups()
                self.isInstallingWubi = false
            } catch {
                self.recipeLogs.append("❌ \(error.localizedDescription)")
                self.isInstallingWubi = false
                self.showToast("五笔·拼音混输安装失败，请查看下方日志", isError: true)
            }
        }
    }

    // MARK: - Per-App Options

    func upsertAppOption(_ option: SquirrelAppOption) {
        var clean = option
        clean.isSystemDefault = false
        if let idx = squirrelCustom.appOptions.firstIndex(where: { $0.bundleID == clean.bundleID }) {
            squirrelCustom.appOptions[idx] = clean
        } else {
            squirrelCustom.appOptions.append(clean)
        }
    }

    func removeAppOption(bundleID: String) {
        squirrelCustom.appOptions.removeAll { $0.bundleID == bundleID }
    }

    func addDeveloperAppPresets() {
        let presets: [(String, Bool, AppInlineMode, Bool)] = [
            ("com.apple.Terminal", true, .forceNoInline, false),
            ("com.googlecode.iterm2", true, .forceNoInline, false),
            ("dev.warp.Warp-Stable", true, .inheritGlobal, false),
            ("com.microsoft.VSCode", true, .inheritGlobal, false),
            ("com.todesktop.230313mzl4w4u92", true, .inheritGlobal, false), // Cursor
            ("com.apple.dt.Xcode", true, .inheritGlobal, false),
            ("com.google.Chrome", false, .forceInline, false),
            ("ru.keepcoder.Telegram", false, .forceInline, false)
        ]
        var added = 0
        for (bid, ascii, inline, vim) in presets {
            if !squirrelCustom.appOptions.contains(where: { $0.bundleID == bid }) {
                squirrelCustom.appOptions.append(SquirrelAppOption(
                    bundleID: bid,
                    asciiMode: ascii,
                    inlineMode: inline,
                    vimMode: vim,
                    isSystemDefault: false
                ))
                added += 1
            }
        }
        showToast(added > 0 ? "已添加 \(added) 条常用开发/终端英文规则" : "常用开发工具规则均已存在")
    }

    // MARK: - Backup & Restore

    func restoreBackup(_ snapshot: RimeBackupSnapshot) {
        Task {
            do {
                try manager.restoreBackup(snapshot)
                reloadFromDisk()
                _ = try await SquirrelBridge.deploy(executableURL: manager.squirrelExecutableURL)
                showToast("已恢复历史快照并重新部署")
            } catch {
                showToast("恢复快照失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    func openUserRimeFolder() {
        NSWorkspace.shared.open(manager.userDir)
    }

    // MARK: - Live YAML Preview

    var generatedSquirrelCustomYAML: String {
        RimeYAMLCodec.serializeSquirrelCustom(squirrelCustom, allAvailableSchemes: allAvailableSchemes)
    }

    var generatedDefaultCustomYAML: String {
        RimeYAMLCodec.serializeDefaultCustom(defaultCustom)
    }

    var currentInstallationYAML: String {
        let raw = manager.readRawFile(named: "installation.yaml") ?? "# 尚未生成 installation.yaml（首次部署鼠须管后自动创建）\n"
        if syncDirDraft != savedSyncDir && !syncDirDraft.isEmpty {
            return RimeYAMLCodec.updateSyncDir(in: raw, newSyncDir: syncDirDraft)
        }
        return raw
    }

    func showToast(_ message: String, isError: Bool = false) {
        toastDismissTask?.cancel()
        toast = ToastBanner(message: message, isError: isError)
        toastDismissTask = Task {
            try? await Task.sleep(nanoseconds: 3_600_000_000)
            if !Task.isCancelled {
                self.toast = nil
            }
        }
    }
}
