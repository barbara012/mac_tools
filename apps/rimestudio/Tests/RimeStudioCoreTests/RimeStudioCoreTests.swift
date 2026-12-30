import Foundation
import XCTest
@testable import RimeStudioCore

final class RimeStudioCoreTests: XCTestCase {

    // MARK: - 1. BGR / ABGR Color Codec

    func testColorCodecBGRAndABGRRoundTrip() {
        // Pure red in RGB (#FF0000) is 0x0000FF in Squirrel BGR
        let red = RimeRGBA(hexRGB: 0xFF0000)
        XCTAssertEqual(RimeColorCodec.toRimeHex(red), "0x0000FF")
        XCTAssertEqual(RimeColorCodec.toDisplayRGBHex(red), "#FF0000")

        // Pure blue in RGB (#0000FF) is 0xFF0000 in Squirrel BGR
        let blue = RimeRGBA(hexRGB: 0x0000FF)
        XCTAssertEqual(RimeColorCodec.toRimeHex(blue), "0xFF0000")

        // WeChat green (#07C160) -> B=0x60, G=0xC1, R=0x07 -> 0x60C107
        let wechatGreen = RimeRGBA(hexRGB: 0x07C160)
        XCTAssertEqual(RimeColorCodec.toRimeHex(wechatGreen), "0x60C107")
        let parsedGreen = RimeColorCodec.parseRimeHex("0x60C107")
        XCTAssertNotNil(parsedGreen)
        XCTAssertEqual(RimeColorCodec.toDisplayRGBHex(parsedGreen!), "#07C160")

        // 8-digit ABGR with alpha (e.g. 0x80FF8811 -> A=0x80, B=0xFF, G=0x88, R=0x11)
        let parsedAlpha = RimeColorCodec.parseRimeHex("0x80FF8811")
        XCTAssertNotNil(parsedAlpha)
        XCTAssertEqual(RimeColorCodec.toRimeHex(parsedAlpha!), "0x80FF8811")
        XCTAssertEqual(parsedAlpha!.r, Double(0x11) / 255.0, accuracy: 0.001)
        XCTAssertEqual(parsedAlpha!.g, Double(0x88) / 255.0, accuracy: 0.001)
        XCTAssertEqual(parsedAlpha!.b, Double(0xFF) / 255.0, accuracy: 0.001)
        XCTAssertEqual(parsedAlpha!.a, Double(0x80) / 255.0, accuracy: 0.001)

        // Quoted lowercase hex and invalid inputs
        XCTAssertNotNil(RimeColorCodec.parseRimeHex("'0x60c107'"))
        XCTAssertNil(RimeColorCodec.parseRimeHex("0x1234"))
        XCTAssertNil(RimeColorCodec.parseRimeHex("not-a-color"))
    }

    // MARK: - 2. SimpleYAMLParser Edge Cases

    func testSimpleYAMLParserCommentsUnicodeFlowAndSameIndentSequence() {
        let yaml = """
        # Top comment
        schema:
          schema_id: rime_ice # inline comment
          name: "雾凇拼音 # 简体"
          description: |
            第一行描述
            第二行描述
        switcher:
          hotkeys:
          - Control+grave
          - "F4"
        style:
          candidate_format: "[label]\\u2005[candidate]\\u2005[comment]"
          inline_list: [a, "b, c", 'd']
          color: 0x60C107
        """

        let root = SimpleYAMLParser.parse(yaml)
        XCTAssertEqual(root.lookup(path: "schema/schema_id")?.stringValue, "rime_ice")
        XCTAssertEqual(root.lookup(path: "schema/name")?.stringValue, "雾凇拼音 # 简体")
        XCTAssertEqual(root.lookup(path: "schema/description")?.stringValue, "第一行描述\n第二行描述")

        let hotkeys = root.lookup(path: "switcher/hotkeys")?.sequenceItems?.compactMap(\.stringValue)
        XCTAssertEqual(hotkeys, ["Control+grave", "F4"])

        let format = root.lookup(path: "style/candidate_format")?.stringValue
        XCTAssertEqual(format, "[label]\u{2005}[candidate]\u{2005}[comment]")

        let inlineList = root.lookup(path: "style/inline_list")?.sequenceItems?.compactMap(\.stringValue)
        XCTAssertEqual(inlineList, ["a", "b, c", "d"])
    }

    // MARK: - 3. Squirrel Custom Round-Trip & Unmanaged Key Preservation

    func testSquirrelCustomRoundTripPreservesUnmanagedKeysAndCustomSchemes() {
        let inputYAML = """
        # encoding: utf-8
        patch:
          keyboard_layout: "com.apple.keylayout.ABC"
          show_notifications_when: never
          status_icon/show: false
          style/color_scheme: my_custom_mint
          style/color_scheme_dark: rimestudio_wechat_dark
          style/candidate_list_layout: linear
          style/corner_radius: 12
          style/font_point: 17
          preset_color_schemes/my_custom_mint:
            name: "薄荷定制"
            author: "Tester"
            back_color: 0xF5F8F6
            text_color: 0x666666
            hilited_text_color: 0x111111
            candidate_text_color: 0x222222
            hilited_candidate_text_color: 0xFFFFFF
            hilited_candidate_back_color: 0x60C107
          app_options/com.apple.Terminal:
            ascii_mode: true
            no_inline: true
            vim_mode: true
          custom_user_flag: true
          custom_nested_block:
            alpha: 42
            note: "do not lose me"
        """

        let parsed = RimeYAMLCodec.parseSquirrelCustomYAML(inputYAML)
        XCTAssertEqual(parsed.keyboardLayout, "com.apple.keylayout.ABC")
        XCTAssertEqual(parsed.showNotificationsWhen, .never)
        XCTAssertFalse(parsed.showStatusIcon)
        XCTAssertEqual(parsed.style.colorScheme, "my_custom_mint")
        XCTAssertEqual(parsed.style.colorSchemeDark, "rimestudio_wechat_dark")
        XCTAssertTrue(parsed.style.useSeparateDarkScheme)
        XCTAssertEqual(parsed.style.cornerRadius, 12)
        XCTAssertEqual(parsed.style.fontPoint, 17)
        XCTAssertEqual(parsed.customColorSchemes.count, 1)
        XCTAssertEqual(parsed.customColorSchemes.first?.id, "my_custom_mint")
        XCTAssertEqual(parsed.appOptions.count, 1)
        XCTAssertEqual(parsed.appOptions.first?.bundleID, "com.apple.Terminal")
        XCTAssertEqual(parsed.appOptions.first?.inlineMode, .forceNoInline)
        XCTAssertEqual(parsed.appOptions.first?.vimMode, true)
        XCTAssertNotNil(parsed.preservedPatchEntries["custom_user_flag"])
        XCTAssertNotNil(parsed.preservedPatchEntries["custom_nested_block"])

        let serialized = RimeYAMLCodec.serializeSquirrelCustom(
            parsed,
            allAvailableSchemes: parsed.customColorSchemes + SquirrelColorScheme.studioCuratedThemes
        )
        let reparsed = RimeYAMLCodec.parseSquirrelCustomYAML(serialized)
        XCTAssertEqual(reparsed.keyboardLayout, parsed.keyboardLayout)
        XCTAssertEqual(reparsed.showNotificationsWhen, parsed.showNotificationsWhen)
        XCTAssertEqual(reparsed.showStatusIcon, parsed.showStatusIcon)
        XCTAssertEqual(reparsed.style.colorScheme, parsed.style.colorScheme)
        XCTAssertEqual(reparsed.style.colorSchemeDark, parsed.style.colorSchemeDark)
        XCTAssertEqual(reparsed.customColorSchemes.first?.id, "my_custom_mint")
        XCTAssertEqual(reparsed.appOptions, parsed.appOptions)
        XCTAssertNotNil(reparsed.preservedPatchEntries["custom_user_flag"])
        XCTAssertNotNil(reparsed.preservedPatchEntries["custom_nested_block"])
        XCTAssertTrue(serialized.contains("do not lose me"))
        XCTAssertTrue(serialized.contains("preset_color_schemes/rimestudio_wechat_dark:"))
    }

    func testDisabledSeparateDarkSchemeWritesUnifiedDarkScheme() {
        var cfg = SquirrelCustomConfig()
        cfg.style.colorScheme = "rimestudio_apple_light"
        cfg.style.colorSchemeDark = "rimestudio_apple_dark"
        cfg.style.useSeparateDarkScheme = false

        let yaml = RimeYAMLCodec.serializeSquirrelCustom(
            cfg,
            allAvailableSchemes: SquirrelColorScheme.studioCuratedThemes
        )
        XCTAssertTrue(yaml.contains("style/color_scheme: rimestudio_apple_light"))
        XCTAssertTrue(yaml.contains("style/color_scheme_dark: rimestudio_apple_light"))

        let reparsed = RimeYAMLCodec.parseSquirrelCustomYAML(yaml)
        XCTAssertFalse(reparsed.style.useSeparateDarkScheme)
    }

    // MARK: - 4. Default Custom Round-Trip & KeyBinder

    func testDefaultCustomRoundTripAndUnmanagedPreservation() {
        var cfg = RimeDefaultConfig()
        cfg.enabledSchemas = ["rime_ice", "luna_pinyin_simp"]
        cfg.pageSize = 8
        cfg.switcherHotkeys = ["Control+grave", "F4"]
        cfg.asciiComposer.shiftL = .commitCode
        cfg.asciiComposer.shiftR = .noop
        cfg.keyBinder.pagingWithBrackets = true
        cfg.keyBinder.pagingWithCommaPeriod = false
        cfg.preservedPatchEntries["punctuator/full_shape"] = "\"custom\""

        let yaml = RimeYAMLCodec.serializeDefaultCustom(cfg)
        let reparsed = RimeYAMLCodec.parseDefaultCustomYAML(yaml)

        XCTAssertEqual(reparsed.enabledSchemas, ["rime_ice", "luna_pinyin_simp"])
        XCTAssertEqual(reparsed.pageSize, 8)
        XCTAssertEqual(reparsed.switcherHotkeys, ["Control+grave", "F4"])
        XCTAssertEqual(reparsed.asciiComposer.shiftL, .commitCode)
        XCTAssertEqual(reparsed.asciiComposer.shiftR, .noop)
        XCTAssertTrue(reparsed.keyBinder.pagingWithBrackets)
        XCTAssertFalse(reparsed.keyBinder.pagingWithCommaPeriod)
        XCTAssertNotNil(reparsed.preservedPatchEntries["punctuator/full_shape"])
    }

    // MARK: - 5. Installation YAML Surgical SyncDir Update

    func testUpdateSyncDirPreservesExistingInstallationFields() {
        let original = """
        distribution_code_name: Squirrel
        distribution_name: "鼠鬚管"
        distribution_version: 1.1.2
        install_time: "Sun Dec 29 10:00:00 2026"
        installation_id: "macbook-pro-m4"
        rime_version: 1.19.0
        """

        let updated = RimeYAMLCodec.updateSyncDir(in: original, newSyncDir: "/tmp/RimeSync")
        let info = RimeYAMLCodec.parseInstallationYAML(updated)
        XCTAssertEqual(info.installationID, "macbook-pro-m4")
        XCTAssertEqual(info.distributionVersion, "1.1.2")
        XCTAssertEqual(info.rimeVersion, "1.19.0")
        XCTAssertEqual(info.syncDir, "/tmp/RimeSync")

        let updatedAgain = RimeYAMLCodec.updateSyncDir(in: updated, newSyncDir: "/Volumes/Cloud/Rime")
        let infoAgain = RimeYAMLCodec.parseInstallationYAML(updatedAgain)
        XCTAssertEqual(infoAgain.syncDir, "/Volumes/Cloud/Rime")
        XCTAssertEqual(updatedAgain.components(separatedBy: "sync_dir:").count - 1, 1)
    }

    // MARK: - 6. System Squirrel YAML & Schema Metadata Parsing

    func testSystemSquirrelYAMLAndSchemaMetadataParsing() {
        let sampleSystemYAML = """
        style:
          color_scheme: native
          candidate_list_layout: stacked
          corner_radius: 5
          font_point: 16
        preset_color_schemes:
          aqua:
            name: 碧水／Aqua
            author: 佛振
            back_color: 0xeeeceeee
            text_color: 0x606060
            hilited_text_color: 0x000000
            candidate_text_color: 0x000000
            hilited_candidate_text_color: 0xffffff
            hilited_candidate_back_color: 0xea790a
        app_options:
          com.apple.Terminal:
            ascii_mode: true
            no_inline: true
        """

        let parsed = RimeYAMLCodec.parseSystemSquirrelYAML(sampleSystemYAML)
        XCTAssertEqual(parsed.schemes.count, 1)
        XCTAssertEqual(parsed.schemes.first?.id, "aqua")
        XCTAssertEqual(parsed.schemes.first?.name, "碧水／Aqua")
        XCTAssertEqual(parsed.appOptions.count, 1)
        XCTAssertEqual(parsed.appOptions.first?.bundleID, "com.apple.Terminal")
        XCTAssertEqual(parsed.baseStyle.candidateListLayout, .stacked)

        let schemaText = """
        schema:
          schema_id: rime_ice
          name: 雾凇拼音
          version: "2026.12"
          description: |
            长期维护的简体词库方案
        """
        let meta = RimeYAMLCodec.parseSchemaMetadata(schemaText, source: .userDirectory, filePath: "/tmp/rime_ice.schema.yaml")
        XCTAssertEqual(meta?.schemaID, "rime_ice")
        XCTAssertEqual(meta?.name, "雾凇拼音")
        XCTAssertEqual(meta?.version, "2026.12")
        XCTAssertEqual(meta?.description, "长期维护的简体词库方案")

        // When running on a machine with Squirrel installed, also validate real SharedSupport/squirrel.yaml parsing
        let realSysPath = "/Library/Input Methods/Squirrel.app/Contents/SharedSupport/squirrel.yaml"
        if let realText = try? String(contentsOfFile: realSysPath, encoding: .utf8) {
            let realParsed = RimeYAMLCodec.parseSystemSquirrelYAML(realText)
            XCTAssertGreaterThanOrEqual(realParsed.schemes.count, 5)
            XCTAssertGreaterThanOrEqual(realParsed.appOptions.count, 1)
        }
    }

    // MARK: - 7. Workspace Save, Automatic Backup & Restore

    func testWorkspaceSaveBackupAndRestoreRoundTrip() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("RimeStudioTests-\(UUID().uuidString)", isDirectory: true)
        let userDir = tempRoot.appendingPathComponent("Rime", isDirectory: true)
        let backupDir = tempRoot.appendingPathComponent("Backups", isDirectory: true)
        defer { try? fm.removeItem(at: tempRoot) }

        try fm.createDirectory(at: userDir, withIntermediateDirectories: true)
        let manager = RimeWorkspaceManager(
            userDir: userDir,
            squirrelAppURL: tempRoot.appendingPathComponent("NonExistentSquirrel.app"),
            backupRootDir: backupDir
        )

        // Initial save (v1)
        var s1 = SquirrelCustomConfig()
        s1.style.colorScheme = "rimestudio_wechat_light"
        s1.style.fontPoint = 16
        var d1 = RimeDefaultConfig()
        d1.pageSize = 6
        d1.enabledSchemas = ["luna_pinyin_simp"]

        try manager.saveConfigurations(
            squirrelCustom: s1,
            defaultCustom: d1,
            allAvailableSchemes: SquirrelColorScheme.studioCuratedThemes,
            syncDirOverride: nil,
            backupReason: "首次写入"
        )

        // Second save (v2) — must automatically snapshot v1 into Backups
        var s2 = s1
        s2.style.fontPoint = 20
        var d2 = d1
        d2.pageSize = 9

        try manager.saveConfigurations(
            squirrelCustom: s2,
            defaultCustom: d2,
            allAvailableSchemes: SquirrelColorScheme.studioCuratedThemes,
            syncDirOverride: nil,
            backupReason: "修改字号"
        )

        let snapAfterV2 = manager.loadWorkspace()
        XCTAssertEqual(snapAfterV2.squirrelCustom.style.fontPoint, 20)
        XCTAssertEqual(snapAfterV2.defaultCustom.pageSize, 9)
        XCTAssertGreaterThanOrEqual(snapAfterV2.backups.count, 1)

        // Restore the v1 backup snapshot
        let v1Backup = try XCTUnwrap(snapAfterV2.backups.first)
        try manager.restoreBackup(v1Backup)

        let snapRestored = manager.loadWorkspace()
        XCTAssertEqual(snapRestored.squirrelCustom.style.fontPoint, 16)
        XCTAssertEqual(snapRestored.defaultCustom.pageSize, 6)
    }

    // MARK: - 8. Official Squirrel Release Parsing, Security & Version Compare

    func testSquirrelOfficialReleaseParsingAndSecurity() {
        let json = """
        {
          "tag_name": "1.1.2",
          "html_url": "https://github.com/rime/squirrel/releases/tag/1.1.2",
          "published_at": "2026-01-14T00:24:56Z",
          "body": "Release notes",
          "assets": [
            {
              "name": "Squirrel-1.1.2.pkg",
              "size": 25498033,
              "digest": "sha256:614746013212937623d5bbab9901e9c43d1ec937aa32307d6b6092a05e308287",
              "browser_download_url": "https://github.com/rime/squirrel/releases/download/1.1.2/Squirrel-1.1.2.pkg"
            }
          ]
        }
        """
        let rel = SquirrelReleaseHelper.parseGitHubReleaseJSON(Data(json.utf8))
        XCTAssertNotNil(rel)
        XCTAssertEqual(rel?.version, "1.1.2")
        XCTAssertEqual(rel?.assetName, "Squirrel-1.1.2.pkg")
        XCTAssertEqual(rel?.sizeBytes, 25498033)
        XCTAssertEqual(rel?.sha256, "614746013212937623d5bbab9901e9c43d1ec937aa32307d6b6092a05e308287")

        // Fallback redirect parser (used on GitHub API rate limit)
        let redirectURL = URL(string: "https://github.com/rime/squirrel/releases/tag/1.2.0")!
        let fallback = SquirrelReleaseHelper.parseFallbackRedirectURL(redirectURL)
        XCTAssertEqual(fallback?.version, "1.2.0")
        XCTAssertEqual(fallback?.downloadURL, "https://github.com/rime/squirrel/releases/download/1.2.0/Squirrel-1.2.0.pkg")

        // URL allowlist rejections
        XCTAssertFalse(SquirrelReleaseHelper.isValidOfficialPkgURL("https://evil.example.com/Squirrel-1.1.2.pkg"))
        XCTAssertFalse(SquirrelReleaseHelper.isValidOfficialPkgURL("https://github.com/rime/squirrel/releases/download/1.1.2/../evil.pkg"))
        XCTAssertFalse(SquirrelReleaseHelper.isValidOfficialPkgURL("https://github.com/rime/squirrel/releases/download/1.1.2/Squirrel-1.1.2.dmg"))

        // Semantic version comparison
        XCTAssertTrue(SquirrelReleaseHelper.isNewerVersion(local: "1.1.2", remote: "1.2.0"))
        XCTAssertTrue(SquirrelReleaseHelper.isNewerVersion(local: "1.2.9", remote: "1.10.0"))
        XCTAssertFalse(SquirrelReleaseHelper.isNewerVersion(local: "1.1.2", remote: "1.1.2"))
        XCTAssertFalse(SquirrelReleaseHelper.isNewerVersion(local: "1.2.0", remote: "1.1.9"))
        XCTAssertTrue(SquirrelReleaseHelper.isNewerVersion(local: "", remote: "1.1.2"))

        // AppleScript installer quoting & rejection
        let script = SquirrelReleaseHelper.buildPkgInstallAppleScript(pkgPath: "/tmp/O'Neil/Squirrel-1.1.2.pkg")
        XCTAssertNotNil(script)
        XCTAssertTrue(script!.contains("/usr/sbin/installer -pkg"))
        XCTAssertTrue(script!.contains("with administrator privileges"))
        XCTAssertNil(SquirrelReleaseHelper.buildPkgInstallAppleScript(pkgPath: "/tmp/not_a_pkg.sh"))

        // pkgutil signature validation
        XCTAssertTrue(SquirrelReleaseHelper.isValidPkgSignatureOutput("Status: signed by a developer certificate issued by Apple for distribution"))
        XCTAssertFalse(SquirrelReleaseHelper.isValidPkgSignatureOutput("Status: package is not signed"))
        XCTAssertFalse(SquirrelReleaseHelper.isValidPkgSignatureOutput("Status: signed by a developer certificate (expired)"))
    }
}
