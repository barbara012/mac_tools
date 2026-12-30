import Foundation
import XCTest
@testable import CleanLens

final class CleanLensEngineTests: XCTestCase {

    private func makeTempDir(_ label: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("CleanLensTests-\(label)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    // MARK: - 1. SafeCleaner Guardrails & Symlink Escape Defense

    func testSafeCleanerBlocksCriticalAndWeChatDBPaths() async throws {
        let cleaner = SafeCleaner()
        let home = FileManager.default.homeDirectoryForCurrentUser.path

        let forbiddenPaths = [
            "/",
            "/System",
            "/System/Library/CoreServices",
            "/Applications",
            "/Applications/CleanLens.app",
            home,
            "\(home)/Desktop",
            "\(home)/Documents",
            "\(home)/Downloads",
            "\(home)/Library",
            "\(home)/Library/Keychains/login.keychain-db",
            "\(home)/.ssh/id_ed25519",
            "\(home)/.gnupg/secring.gpg",
            "\(home)/Library/CloudStorage/OneDrive/file.txt",
            "\(home)/Library/Mobile Documents/com~apple~CloudDocs/doc.pdf",
            "\(home)/Library/Application Support/MobileSync/Backup",
            "\(home)/Library/Application Support/CleanLens/history.json",
            // Default & custom/external WeChat SQLCipher DBs MUST ALL BE BLOCKED!
            "\(home)/Library/Containers/com.tencent.xinWeChat/Data/Documents/xwechat_files",
            "\(home)/Library/Containers/com.tencent.xinWeChat/Data/Documents/xwechat_files/wxid_abc/db_storage",
            "\(home)/Library/Containers/com.tencent.xinWeChat/Data/Documents/xwechat_files/wxid_abc/db_storage/message/message_0.db",
            "\(home)/Library/Containers/com.tencent.xinWeChat/Data/Documents/xwechat_files/wxid_abc/db_storage/contact/contact.db-wal",
            "\(home)/CustomWeChat/xwechat_files/wxid_abc/db_storage/session.db",
            "/Volumes/MySSD/xwechat_files/wxid_abc/db_storage/message_0.db",
            "/Volumes/MySSD" // volume root must never be removable!
        ]

        for path in forbiddenPaths {
            do {
                try await cleaner.validateSafeToRemove(
                    URL(fileURLWithPath: path),
                    allowExternalVolumeMedia: true
                )
                XCTFail("Expected SafeCleaner to block forbidden path: \(path)")
            } catch {
                // Expected!
            }
        }

        // Valid external WeChat video media file IS allowed when allowExternalVolumeMedia == true
        try await cleaner.validateSafeToRemove(
            URL(fileURLWithPath: "/Volumes/MySSD/xwechat_files/wxid_abc/msg/video/2026-12/sample.mp4"),
            allowExternalVolumeMedia: true
        )
    }

    func testSafeCleanerBlocksSymlinkDirectoryEscape() async throws {
        let cleaner = SafeCleaner()
        let tmp = try makeTempDir("symlink")
        defer { try? FileManager.default.removeItem(at: tmp) }

        // Create a real sentinel directory with an important file inside tmp
        let preciousTarget = tmp.appendingPathComponent("precious_dir", isDirectory: true)
        try FileManager.default.createDirectory(at: preciousTarget, withIntermediateDirectories: true)
        let sentinelFile = preciousTarget.appendingPathComponent("must_survive.txt")
        try Data("important".utf8).write(to: sentinelFile)

        // Symlink pointing to preciousTarget
        let evilLink = tmp.appendingPathComponent("fake_cache_link")
        try FileManager.default.createSymbolicLink(at: evilLink, withDestinationURL: preciousTarget)

        // Attempt to delete contents of a symlinked directory MUST be refused and sentinel MUST survive!
        let junk = JunkItem(
            id: "test-evil",
            name: "Evil Symlink",
            detail: "",
            path: evilLink.path,
            category: .appCaches,
            risk: .safe,
            sizeBytes: 100,
            fileCount: 1,
            actionKind: .deleteContents,
            isSelected: true
        )
        let outcome = await cleaner.cleanJunkItems([junk], mode: .permanentDelete) { _ in }
        XCTAssertEqual(outcome.succeededCount, 0)
        XCTAssertEqual(outcome.failedItems.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: sentinelFile.path), "Sentinel inside symlink target must remain untouched!")

        // Also verify symlink pointing to ~/Documents is rejected by validateSafeToRemove
        let docsLink = tmp.appendingPathComponent("link_to_docs")
        let homeDocs = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents")
        try FileManager.default.createSymbolicLink(at: docsLink, withDestinationURL: homeDocs)
        let docsJunk = JunkItem(
            id: "test-docs-link",
            name: "Docs Symlink",
            detail: "",
            path: docsLink.path,
            category: .appCaches,
            risk: .safe,
            sizeBytes: 100,
            fileCount: 1,
            actionKind: .deleteContents,
            isSelected: true
        )
        let docsOutcome = await cleaner.cleanJunkItems([docsJunk], mode: .permanentDelete) { _ in }
        XCTAssertEqual(docsOutcome.succeededCount, 0)
        XCTAssertEqual(docsOutcome.failedItems.count, 1)
    }

    // MARK: - 2. AppUninstaller Strict Token Boundary & Sibling App Protection

    func testAppUninstallerBoundaryAndSiblingExclusion() {
        let baseApp = InstalledAppItem(
            id: "/Applications/Bar.app",
            name: "Bar",
            bundleID: "com.foo.bar",
            version: "1.0",
            appPath: "/Applications/Bar.app",
            appSizeBytes: 1000,
            teamID: "TEAM123456",
            lastUsedDate: nil,
            isRunning: false,
            artifacts: [],
            isScanningArtifacts: false
        )

        let rules = AppUninstaller.MatchRules(
            app: baseApp,
            otherInstalledBundleIDs: ["com.foo.bar.canary", "com.foo.barista"],
            hasSameTeamSibling: true
        )

        // True positives (exact or strict delimited sub-identifiers)
        XCTAssertTrue(rules.matches(entryName: "com.foo.bar.plist", allowPrefix: true))
        XCTAssertTrue(rules.matches(entryName: "com.foo.bar.helper", allowPrefix: true))
        XCTAssertTrue(rules.matches(entryName: "com.foo.bar.LSSharedFileList.plist", allowPrefix: true))
        XCTAssertTrue(rules.matches(entryName: "com.foo.bar.savedState", allowPrefix: true))
        XCTAssertTrue(rules.matchesGroupContainer("group.com.foo.bar"))
        XCTAssertTrue(rules.matchesGroupContainer("TEAM123456.com.foo.bar.shared"))

        // Critical false-positive rejections!
        XCTAssertFalse(rules.matches(entryName: "com.foo.barista.plist", allowPrefix: true), "Must not match prefix without delimiter!")
        XCTAssertFalse(rules.matches(entryName: "com.foo.bar2.plist", allowPrefix: true), "Must not match com.foo.bar2!")
        XCTAssertFalse(rules.matches(entryName: "com.foo.bar.canary.plist", allowPrefix: true), "Must protect installed sibling app com.foo.bar.canary!")
        XCTAssertFalse(rules.matchesGroupContainer("group.com.foo.bar.canary"), "Must protect installed sibling group container!")
        XCTAssertFalse(rules.matches(entryName: "com.apple.bar.plist", allowPrefix: true), "Must never match Apple system files!")
        XCTAssertFalse(rules.matches(entryName: "com.cleanlens.mac.plist", allowPrefix: true), "Must never match CleanLens itself!")
    }

    // MARK: - 3. WeChat 3-Stage Zero-False-Positive Duplicate Detection

    func testWeChatThreeStageDedupRejectsMiddleDiffCollision() throws {
        let tmp = try makeTempDir("dedup")
        defer { try? FileManager.default.removeItem(at: tmp) }

        // 300 KB files: larger than head(64K) + mid(64K) + tail(64K) = 192K
        let size = 300_000
        var baseData = Data(repeating: 0x41, count: size)
        // Put distinct pattern at head, mid, and tail
        for i in 0..<64 { baseData[i] = UInt8(i) }
        for i in 0..<64 { baseData[(size / 2) + i] = UInt8(i ^ 0x55) }
        for i in 0..<64 { baseData[size - 64 + i] = UInt8(i ^ 0xAA) }

        // Adversarial near-duplicate: IDENTICAL size, head 64KB, mid 64KB, tail 64KB — differs by ONLY 1 BYTE at offset 80,000!
        var sneakyDifferentData = baseData
        sneakyDifferentData[80_000] = 0xFF

        let urlA = tmp.appendingPathComponent("videoA.mp4")
        let urlB = tmp.appendingPathComponent("videoB.mp4")
        let urlC = tmp.appendingPathComponent("videoC_sneaky_diff.mp4")

        try baseData.write(to: urlA)
        try baseData.write(to: urlB)
        try sneakyDifferentData.write(to: urlC)

        var videos = [
            WeChatMediaItem(id: urlA.path, name: "videoA.mp4", path: urlA.path, sizeBytes: Int64(size), logicalBytes: Int64(size), modifiedDate: Date(), monthKey: "2026-12", kind: .video, fileExtension: "mp4", accountID: "acc", sessionHash: nil, isLegacy: false),
            WeChatMediaItem(id: urlB.path, name: "videoB.mp4", path: urlB.path, sizeBytes: Int64(size), logicalBytes: Int64(size), modifiedDate: Date().addingTimeInterval(-3600), monthKey: "2026-12", kind: .video, fileExtension: "mp4", accountID: "acc", sessionHash: nil, isLegacy: false),
            WeChatMediaItem(id: urlC.path, name: "videoC_sneaky_diff.mp4", path: urlC.path, sizeBytes: Int64(size), logicalBytes: Int64(size), modifiedDate: Date().addingTimeInterval(-7200), monthKey: "2026-12", kind: .video, fileExtension: "mp4", accountID: "acc", sessionHash: nil, isLegacy: false)
        ]
        var files: [WeChatMediaItem] = []
        var images: [WeChatMediaItem] = []

        let groups = WeChatStorageScanner.detectDuplicates(videos: &videos, files: &files, images: &images)

        XCTAssertEqual(groups.count, 1, "Only the 2 truly byte-identical files must form a duplicate group")
        XCTAssertEqual(Set(groups[0].itemIDs), Set([urlA.path, urlB.path]), "Adversarial 1-byte-middle-diff file MUST NOT be flagged as duplicate!")
        XCTAssertNil(videos[2].duplicateGroupID)
    }

    // MARK: - 4. FastDiskSizer Hardlink Dedup & Symlink Non-Traversal

    func testFastDiskSizerHardlinkAndSymlinkBehavior() throws {
        let tmp = try makeTempDir("sizer")
        defer { try? FileManager.default.removeItem(at: tmp) }

        let file1 = tmp.appendingPathComponent("original.bin")
        let hardlink = tmp.appendingPathComponent("hardlink.bin")
        try Data(repeating: 0x7A, count: 65_536).write(to: file1)
        try FileManager.default.linkItem(at: file1, to: hardlink)

        // Create a symlink to an external directory with another 65KB file
        let outsideDir = try makeTempDir("sizer-outside")
        defer { try? FileManager.default.removeItem(at: outsideDir) }
        try Data(repeating: 0x33, count: 65_536).write(to: outsideDir.appendingPathComponent("outside.bin"))
        let symLink = tmp.appendingPathComponent("link_to_outside")
        try FileManager.default.createSymbolicLink(at: symLink, withDestinationURL: outsideDir)

        let singleStats = FastDiskSizer.measure(url: file1)
        let dirStats = FastDiskSizer.measure(url: tmp)

        XCTAssertEqual(dirStats.files, 1, "Hardlink must not be double-counted and symlink must not be traversed!")
        XCTAssertEqual(dirStats.bytes, singleStats.bytes, "Total bytes must equal a single physical copy!")
        XCTAssertTrue(FastDiskSizer.isSymbolicLink(path: symLink.path))
        XCTAssertFalse(FastDiskSizer.isRealDirectory(path: symLink.path))
    }

    // MARK: - 5. Admin-Elevated Uninstall Command Safety & POSIX Quoting

    func testElevatedRemovalCommandSafetyAndQuoting() async throws {
        let cleaner = SafeCleaner()

        // 1. POSIX single-quoting neutralizes quotes, spaces, `$()`, and backticks
        let tricky = "/Applications/Bob's $(whoami) `id` App.app"
        let quoted = SafeCleaner.shellSingleQuote(tricky)
        XCTAssertEqual(quoted, "'/Applications/Bob'\\''s $(whoami) `id` App.app'")
        XCTAssertNil(SafeCleaner.shellSingleQuote("/Applications/bad\0name.app"), "NUL bytes must be rejected!")

        // 2. Valid third-party app builds safe single-quoted mv + symlink-safe chown -Rh
        let script = try await cleaner.buildElevatedRemovalScript(
            urls: [URL(fileURLWithPath: "/Applications/CADReader.app")],
            mode: .moveToTrash
        )
        XCTAssertTrue(script.contains("/bin/mv -f -- '/Applications/CADReader.app'"))
        XCTAssertTrue(script.contains("/usr/sbin/chown -Rh "))

        // 3. Forbidden apps & system paths MUST be rejected before any admin prompt can ever occur!
        let rejectedURLs = [
            URL(fileURLWithPath: "/Applications/Safari.app"),
            URL(fileURLWithPath: "/Applications/CleanLens.app"),
            URL(fileURLWithPath: "/System/Applications/Mail.app"),
            URL(fileURLWithPath: "/Library/LaunchAgents/com.apple.test.plist"),
            URL(fileURLWithPath: FileManager.default.homeDirectoryForCurrentUser.path)
        ]
        for u in rejectedURLs {
            do {
                _ = try await cleaner.buildElevatedRemovalScript(urls: [u], mode: .moveToTrash)
                XCTFail("Elevated command builder must reject protected path: \(u.path)")
            } catch {
                // Expected!
            }
        }
    }

    // MARK: - 6. getattrlistbulk vs fts_open Differential Accuracy Test

    func testGetattrlistbulkMatchesFTSExactly() throws {
        let tmp = try makeTempDir("bulk-parity")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let outside = try makeTempDir("bulk-outside")
        defer { try? FileManager.default.removeItem(at: outside) }

        let fm = FileManager.default
        let nested = tmp.appendingPathComponent("深层目录/sub_a/sub_b", isDirectory: true)
        let emptyDir = tmp.appendingPathComponent("empty_dir", isDirectory: true)
        try fm.createDirectory(at: nested, withIntermediateDirectories: true)
        try fm.createDirectory(at: emptyDir, withIntermediateDirectories: true)

        // Tiny inline file + multi-block file + Unicode filename + hardlink + symlink to outside
        let tiny = tmp.appendingPathComponent("tiny.txt")
        let big = nested.appendingPathComponent("模型权重_测试.bin")
        let hard = tmp.appendingPathComponent("hard_copy.bin")
        let outsideFile = outside.appendingPathComponent("should_not_count.bin")
        let symDir = tmp.appendingPathComponent("escape_link")

        try Data("hi".utf8).write(to: tiny)
        try Data(repeating: 0x5A, count: 131_072).write(to: big)
        try fm.linkItem(at: big, to: hard)
        try Data(repeating: 0x11, count: 262_144).write(to: outsideFile)
        try fm.createSymbolicLink(at: symDir, withDestinationURL: outside)

        let bulkStats = FastDiskSizer.measure(url: tmp)
        let ftsStats = FastDiskSizer.measureWithFTS(path: tmp.path)

        XCTAssertEqual(bulkStats.files, 2, "Must count tiny.txt + 1 deduplicated hardlink and ignore symlinked outside dir")
        XCTAssertEqual(bulkStats.files, ftsStats.files, "getattrlistbulk file count must match fts_open exactly")
        XCTAssertEqual(bulkStats.bytes, ftsStats.bytes, "getattrlistbulk byte total must match fts_open exactly")
        XCTAssertGreaterThanOrEqual(bulkStats.bytes, 131_072)
    }

    // MARK: - 7. Ollama Manifest Shared-Layer Sizing & Injection Defense

    func testOllamaManifestSharedLayerSizingAndNameValidation() throws {
        let tmp = try makeTempDir("ollama")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let fm = FileManager.default

        let manifestsBase = tmp.appendingPathComponent("manifests/registry.ollama.ai/library", isDirectory: true)
        let blobsDir = tmp.appendingPathComponent("blobs", isDirectory: true)
        try fm.createDirectory(at: manifestsBase.appendingPathComponent("qwen2.5", isDirectory: true), withIntermediateDirectories: true)
        try fm.createDirectory(at: manifestsBase.appendingPathComponent("qwen2.5-coder", isDirectory: true), withIntermediateDirectories: true)
        try fm.createDirectory(at: blobsDir, withIntermediateDirectories: true)

        let sharedBlob = blobsDir.appendingPathComponent("sha256-sharedbase")
        let uniqueBlobA = blobsDir.appendingPathComponent("sha256-uniquea")
        let uniqueBlobB = blobsDir.appendingPathComponent("sha256-uniqueb")
        try Data(repeating: 0x01, count: 65_536).write(to: sharedBlob)
        try Data(repeating: 0x02, count: 16_384).write(to: uniqueBlobA)
        try Data(repeating: 0x03, count: 32_768).write(to: uniqueBlobB)

        let sharedDiskSize = FastDiskSizer.measure(url: sharedBlob).bytes
        let uniqueADiskSize = FastDiskSizer.measure(url: uniqueBlobA).bytes
        let uniqueBDiskSize = FastDiskSizer.measure(url: uniqueBlobB).bytes

        let manifestA = """
        {"config":{"digest":"sha256:uniquea","size":16384},"layers":[{"digest":"sha256:sharedbase","size":65536}]}
        """
        let manifestB = """
        {"config":{"digest":"sha256:uniqueb","size":32768},"layers":[{"digest":"sha256:sharedbase","size":65536}]}
        """
        try Data(manifestA.utf8).write(to: manifestsBase.appendingPathComponent("qwen2.5/7b"))
        try Data(manifestB.utf8).write(to: manifestsBase.appendingPathComponent("qwen2.5-coder/7b"))

        let models = SystemDataProbes.parseOllamaModels(modelsRoot: tmp)
        XCTAssertEqual(models.count, 2)

        let byName = Dictionary(uniqueKeysWithValues: models.map { ($0.modelName, $0) })
        let modelA = try XCTUnwrap(byName["qwen2.5:7b"])
        let modelB = try XCTUnwrap(byName["qwen2.5-coder:7b"])

        XCTAssertEqual(modelA.totalBytes, sharedDiskSize + uniqueADiskSize)
        XCTAssertEqual(modelA.uniqueBytes, uniqueADiskSize, "Shared base blob must not be counted as uniquely reclaimable!")
        XCTAssertEqual(modelB.totalBytes, sharedDiskSize + uniqueBDiskSize)
        XCTAssertEqual(modelB.uniqueBytes, uniqueBDiskSize)

        // Model name allowlist validation
        XCTAssertTrue(SystemDataProbes.isValidOllamaModelName("qwen2.5:14b"))
        XCTAssertTrue(SystemDataProbes.isValidOllamaModelName("hf.co/bartowski/Llama-3.2:Q4_K_M"))
        XCTAssertFalse(SystemDataProbes.isValidOllamaModelName(""))
        XCTAssertFalse(SystemDataProbes.isValidOllamaModelName("-rf"))
        XCTAssertFalse(SystemDataProbes.isValidOllamaModelName("llama3; rm -rf /"))
        XCTAssertFalse(SystemDataProbes.isValidOllamaModelName("$(whoami)"))
        XCTAssertFalse(SystemDataProbes.isValidOllamaModelName("model with space"))
    }

    // MARK: - 8. Docker system df & Human Byte Parsing

    func testDockerSystemDFParserAndHumanBytes() {
        let sample = """
        {"Type":"Images","TotalCount":"12","Active":"4","Size":"8.5GB","Reclaimable":"3.2GB (37%)"}
        {"Type":"Containers","TotalCount":"4","Active":"2","Size":"120MB","Reclaimable":"45MB (37%)"}
        {"Type":"Build Cache","TotalCount":"64","Active":"0","Size":"4.5GB","Reclaimable":"4.25GB (94%)"}
        """
        let parsed = SystemDataProbes.parseDockerSystemDF(sample)
        XCTAssertEqual(parsed.buildCacheReclaimable, 4_250_000_000)
        XCTAssertEqual(parsed.imagesReclaimable, 3_200_000_000)

        XCTAssertEqual(SystemDataProbes.parseHumanBytes("512MB"), 512_000_000)
        XCTAssertEqual(SystemDataProbes.parseHumanBytes("1.5GiB"), 1_500_000_000)
        XCTAssertEqual(SystemDataProbes.parseHumanBytes("250kB"), 250_000)
        XCTAssertEqual(SafeCleaner.parseDockerReclaimedSpace(from: "Deleted build cache objects\nTotal reclaimed space: 2.4GB\n"), 2_400_000_000)
    }

    // MARK: - 9. Report-Only Protection & Safe Command Allowlist

    func testSafeCleanerSkipsReportOnlyAndRejectsInvalidCommands() async throws {
        let cleaner = SafeCleaner()
        let tmp = try makeTempDir("report-only")
        defer { try? FileManager.default.removeItem(at: tmp) }

        let sentinel = tmp.appendingPathComponent("must_not_delete.raw")
        try Data("precious".utf8).write(to: sentinel)

        let reportItem = JunkItem(
            id: "report:sentinel",
            name: "Virtual Disk (Read-Only)",
            detail: "Read-only insight",
            path: sentinel.path,
            category: .systemData,
            risk: .reportOnly,
            sizeBytes: 8,
            fileCount: 1,
            actionKind: .reportOnly,
            isSelected: true
        )
        XCTAssertFalse(reportItem.isSelected, "reportOnly items must force isSelected = false")
        XCTAssertFalse(reportItem.isSelectable)

        let outcome = await cleaner.cleanJunkItems([reportItem], mode: .permanentDelete) { _ in }
        XCTAssertEqual(outcome.succeededCount, 0)
        XCTAssertEqual(outcome.failedItems.count, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: sentinel.path), "reportOnly target MUST never be deleted!")

        XCTAssertThrowsError(try SafeCleaner.validateSafeCommand(.ollamaRemoveModel("qwen; rm -rf /")))
        XCTAssertThrowsError(try SafeCleaner.validateSafeCommand(.ollamaRemoveModel("--all")))
        XCTAssertNoThrow(try SafeCleaner.validateSafeCommand(.ollamaRemoveModel("qwen2.5:7b")))
        XCTAssertNoThrow(try SafeCleaner.validateSafeCommand(.dockerBuilderPrune))
        XCTAssertNoThrow(try SafeCleaner.validateSafeCommand(.simctlDeleteUnavailable))
    }

    // MARK: - 10. Shell-Safe Command Preview Quoting & Docker.raw Non-Double-Counting

    func testCommandPreviewQuotingAndDockerRawDeduction() {
        let home = "/Users/tester"

        // Simple home path keeps `~` unquoted so zsh/bash expands tilde directly
        XCTAssertEqual(
            JunkItem.shellPathForPreview("\(home)/Library/Caches/com.apple.dt.Xcode", homePath: home),
            "~/Library/Caches/com.apple.dt.Xcode"
        )
        // Paths with spaces or single quotes keep `~/` outside quotes and POSIX-escape the rest
        XCTAssertEqual(
            JunkItem.shellPathForPreview("\(home)/Library/Caches/Bob's App", homePath: home),
            "~/'Library/Caches/Bob'\\''s App'"
        )
        XCTAssertEqual(
            JunkItem.shellPathForPreview("/Library/Application Support/My App", homePath: home),
            "'/Library/Application Support/My App'"
        )

        // Docker.raw deducts Docker CLI reclaimable cache so disk totals never double-count
        XCTAssertEqual(SystemDataProbes.dockerRawRemainingBytes(rawDiskBytes: 100_000_000_000, reclaimableBytes: 12_000_000_000), 88_000_000_000)
        XCTAssertEqual(SystemDataProbes.dockerRawRemainingBytes(rawDiskBytes: 5_000_000_000, reclaimableBytes: 8_000_000_000), 0)
    }

    // MARK: - 11. AppUpdater Version Comparison, Manifest Decoding & Security Validation

    @MainActor
    func testAppUpdaterVersionSecurityAndSwapScript() throws {
        // Semantic version + build tie-breaker
        XCTAssertTrue(AppUpdater.isUpdateNewer(localVersion: "1.1.0", localBuild: 5, remoteVersion: "1.2.0", remoteBuild: 1))
        XCTAssertTrue(AppUpdater.isUpdateNewer(localVersion: "1.2.0", localBuild: 1, remoteVersion: "1.10.0", remoteBuild: 1))
        XCTAssertTrue(AppUpdater.isUpdateNewer(localVersion: "1.1.0", localBuild: 5, remoteVersion: "1.1.0", remoteBuild: 6))
        XCTAssertFalse(AppUpdater.isUpdateNewer(localVersion: "1.1.0", localBuild: 6, remoteVersion: "1.1.0", remoteBuild: 6))
        XCTAssertFalse(AppUpdater.isUpdateNewer(localVersion: "1.2.0", localBuild: 1, remoteVersion: "1.1.9", remoteBuild: 99))

        // macOS compatibility gating
        XCTAssertTrue(AppUpdater.isCompatibleMacOS(minMacOS: 14, currentMajor: 15))
        XCTAssertFalse(AppUpdater.isCompatibleMacOS(minMacOS: 15, currentMajor: 14))

        // Strict GitHub Releases download URL allowlist & SHA-256 format check
        XCTAssertTrue(AppUpdater.isValidDownloadURL("https://github.com/barbara012/mac_tools/releases/download/v1.3.7/CleanLens-arm64.dmg"))
        XCTAssertFalse(AppUpdater.isValidDownloadURL("https://evil.example.com/CleanLens-arm64.dmg"))
        XCTAssertFalse(AppUpdater.isValidDownloadURL("http://github.com/barbara012/mac_tools/releases/download/v1.3.7/CleanLens-arm64.dmg"))
        XCTAssertFalse(AppUpdater.isValidDownloadURL("https://github.com/barbara012/mac_tools/releases/download/v1.3.7/../../evil.dmg"))
        XCTAssertFalse(AppUpdater.isValidDownloadURL("https://github.com/barbara012/mac_tools/releases/download/v1.3.7/not_a_dmg.pkg"))

        let validSHA = String(repeating: "a1b2c3d4", count: 8)
        XCTAssertTrue(AppUpdater.isValidSHA256(validSHA))
        XCTAssertFalse(AppUpdater.isValidSHA256("short"))
        XCTAssertFalse(AppUpdater.isValidSHA256(String(repeating: "z", count: 64)))

        // Install target resolution (handles AppTranslocation & DMG volume safely)
        XCTAssertEqual(
            AppUpdater.resolveInstallTarget(currentBundleURL: URL(fileURLWithPath: "/Applications/CleanLens.app"), expectedBundleName: "CleanLens.app").path,
            "/Applications/CleanLens.app"
        )
        XCTAssertEqual(
            AppUpdater.resolveInstallTarget(currentBundleURL: URL(fileURLWithPath: "/private/var/folders/xx/AppTranslocation/abc/d/CleanLens.app"), expectedBundleName: "CleanLens.app").path,
            "/Applications/CleanLens.app"
        )

        // Manifest decoding round-trip
        let json = """
        {
          "schema_version": 1,
          "generated_at": "2026-12-27T11:00:00Z",
          "release_tag": "v1.3.7",
          "release_url": "https://github.com/barbara012/mac_tools/releases/tag/v1.3.7",
          "apps": {
            "cleanlens": {
              "app_bundle": "CleanLens.app",
              "version": "1.2.0",
              "build": 7,
              "min_macos": 14,
              "dmg": "CleanLens-arm64.dmg",
              "download_url": "https://github.com/barbara012/mac_tools/releases/download/v1.3.7/CleanLens-arm64.dmg",
              "sha256": "\(validSHA)",
              "size_bytes": 1234567
            }
          }
        }
        """
        let manifest = try JSONDecoder().decode(VersionsManifest.self, from: Data(json.utf8))
        XCTAssertEqual(manifest.releaseTag, "v1.3.7")
        let entry = try XCTUnwrap(manifest.apps["cleanlens"])
        XCTAssertEqual(entry.version, "1.2.0")
        XCTAssertEqual(entry.build, 7)

        // Swap script contains rollback & xattr removal with POSIX-quoted paths
        let script = try XCTUnwrap(AppUpdater.buildSwapAndRelaunchScript(
            pid: 99999,
            stagedAppPath: "/tmp/work/staged/CleanLens.app",
            targetAppPath: "/Applications/CleanLens.app",
            backupAppPath: "/tmp/work/backup/CleanLens.app",
            workDirPath: "/tmp/work"
        ))
        XCTAssertTrue(script.contains("/usr/bin/xattr -cr '/Applications/CleanLens.app'"))
        XCTAssertTrue(script.contains("/usr/bin/open '/Applications/CleanLens.app'"))
        XCTAssertTrue(script.contains("HAD_BACKUP"))
        XCTAssertTrue(script.contains("/bin/kill -TERM 99999"))
        XCTAssertTrue(script.contains("/bin/sleep 1; /bin/rm -rf '/tmp/work'"))

        // Local signing identity parsing & preservation priority
        let codesignErr = """
        Executable=/Applications/CleanLens.app/Contents/MacOS/CleanLens
        Identifier=com.cleanlens.mac
        Authority=MacTools Local Signer
        Signature size=1423
        """
        XCTAssertEqual(AppUpdater.parseCodesignAuthority(from: codesignErr), "MacTools Local Signer")
        XCTAssertNil(AppUpdater.parseCodesignAuthority(from: "Identifier=com.cleanlens.mac\nSignature=adhoc\n"))

        // Real `security find-identity -p codesigning` output includes self-signed certs as CSSMERR_TP_NOT_TRUSTED
        let secOut = """
        Policy: Code Signing
          Matching identities
          1) 05325779A6A85D2CC3D54E36DCCA010BAE7607A4 "Expired Cert" (CSSMERR_TP_CERT_EXPIRED)
          2) D8052B3F294812C4458DC47F4019B4E323E3AC29 "Developer ID Application: Example (TEAM123)"
          3) 1111111111111111111111111111111111111111 "Revoked Cert" (CSSMERR_TP_CERT_REVOKED)
          4) B3710B7FF71DC4A7E6230A8F6E7C469FCD1C8A1A "MacTools Local Signer" (CSSMERR_TP_NOT_TRUSTED)
             4 identities found

          Valid identities only
          1) D8052B3F294812C4458DC47F4019B4E323E3AC29 "Developer ID Application: Example (TEAM123)"
             1 valid identities found
        """
        let validIDs = AppUpdater.parseValidSigningIdentities(from: secOut)
        XCTAssertEqual(validIDs, ["Developer ID Application: Example (TEAM123)", "MacTools Local Signer"])
        XCTAssertEqual(AppUpdater.selectLocalSigningIdentity(currentAuthority: "Developer ID Application: Example (TEAM123)", validIdentities: validIDs), "Developer ID Application: Example (TEAM123)")
        XCTAssertEqual(AppUpdater.selectLocalSigningIdentity(currentAuthority: nil, validIdentities: validIDs), "MacTools Local Signer")
        XCTAssertNil(AppUpdater.selectLocalSigningIdentity(currentAuthority: nil, validIdentities: ["Unrelated Cert"]))
    }

    // MARK: - 12. AssetsV2 Exclusion, Simulator Physical Sizing & Space Cache Consistency

    @MainActor
    func testAssetsV2ExclusionAndSpaceCacheConsistency() throws {
        let tmp = try makeTempDir("assets-v2")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let fm = FileManager.default

        let simDir = tmp.appendingPathComponent("com_apple_MobileAsset_iOSSimulatorRuntime", isDirectory: true)
        let siriDir = tmp.appendingPathComponent("com_apple_MobileAsset_UAF_Siri", isDirectory: true)
        let emptyLegacy = tmp.appendingPathComponent("LegacyImages", isDirectory: true)
        try fm.createDirectory(at: simDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: siriDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: emptyLegacy, withIntermediateDirectories: true)

        let simBlob = simDir.appendingPathComponent("runtime.dmg")
        let siriBlob = siriDir.appendingPathComponent("model.bin")
        try Data(repeating: 0x11, count: 131_072).write(to: simBlob)
        try Data(repeating: 0x22, count: 65_536).write(to: siriBlob)

        let simInfo = SystemDataProbes.measureSimulatorRuntimesPhysical(
            assetsV2Root: tmp,
            legacyImagesDir: emptyLegacy,
            mountedVolumesDir: emptyLegacy
        )
        let otherAssets = FastDiskSizer.measureExcludingTopLevelChildren(
            at: tmp,
            excludingNames: ["com_apple_MobileAsset_iOSSimulatorRuntime"]
        )
        let simExact = FastDiskSizer.measure(url: simBlob).bytes
        let siriExact = FastDiskSizer.measure(url: siriBlob).bytes
        XCTAssertEqual(simInfo.bytes, simExact)
        XCTAssertEqual(otherAssets.bytes, siriExact, "AssetsV2 scan must exclude Simulator runtime to prevent double-counting!")

        // Space cache compaction caps oversized directories (e.g. 5000 WeChat images -> 150 nodes)
        let now = Date()
        let old = now.addingTimeInterval(-3600)
        let mockRoot = "/tmp/cleanlens-mock-home"
        let manyNodes = (0..<300).map { i in
            SpaceNode(id: "\(mockRoot)/dir/\(i)", name: "f\(i)", path: "\(mockRoot)/dir/\(i)", sizeBytes: Int64(1000 - i), isDirectory: false, modifiedDate: now)
        }
        var cache: [String: CachedSpaceDirectory] = [
            mockRoot: CachedSpaceDirectory(path: mockRoot, updatedAt: now, nodes: []),
            "\(mockRoot)/Library": CachedSpaceDirectory(path: "\(mockRoot)/Library", updatedAt: old, nodes: manyNodes),
            "\(mockRoot)/Library/Containers": CachedSpaceDirectory(path: "\(mockRoot)/Library/Containers", updatedAt: old, nodes: []),
            "\(mockRoot)/Downloads": CachedSpaceDirectory(path: "\(mockRoot)/Downloads", updatedAt: old, nodes: [])
        ]

        // Ancestor is newer than descendant -> child must be detected as stale!
        XCTAssertTrue(AppState.hasNewerAncestorCache(in: cache, for: "\(mockRoot)/Library/Containers", entryUpdatedAt: old))
        XCTAssertFalse(AppState.hasNewerAncestorCache(in: cache, for: "\(mockRoot)/Library/Containers", entryUpdatedAt: now))

        // Compacting bounds per-directory node count cleanly
        let compacted = AppState.compactSpaceCacheEntries(cache, maxDirectories: 40, maxNodesPerDirectory: 150)
        let libEntry = try XCTUnwrap(compacted.first(where: { $0.path == "\(mockRoot)/Library" }))
        XCTAssertEqual(libEntry.nodes.count, 150)

        // Refreshing Library invalidates its descendants without touching siblings like Downloads
        AppState.invalidateDescendantCaches(in: &cache, under: "\(mockRoot)/Library")
        XCTAssertNil(cache["\(mockRoot)/Library/Containers"])
        XCTAssertNotNil(cache["\(mockRoot)/Library"])
        XCTAssertNotNil(cache["\(mockRoot)/Downloads"])
    }

    // MARK: - 13. macOS Input Method Uninstall Guardrails & WeType Matching Safety

    func testInputMethodUninstallGuardrailsAndWeTypeMatcherNeverTouchesWeChat() async throws {
        let cleaner = SafeCleaner()

        // Parent /Library/Input Methods folder itself MUST remain protected
        do {
            try await cleaner.validateSafeToRemove(
                URL(fileURLWithPath: "/Library/Input Methods"),
                allowThirdPartyAppUninstall: true
            )
            XCTFail("Expected /Library/Input Methods root to be protected")
        } catch {}

        // Apple system input method MUST remain protected
        do {
            try await cleaner.validateSafeToRemove(
                URL(fileURLWithPath: "/Library/Input Methods/com.apple.SCIM.app"),
                allowThirdPartyAppUninstall: true
            )
            XCTFail("Expected Apple Input Method to be protected")
        } catch {}

        // Third-party input method bundle IS allowed ONLY with allowThirdPartyAppUninstall: true
        let weTypeURL = URL(fileURLWithPath: "/Library/Input Methods/WeType.app")
        try await cleaner.validateSafeToRemove(weTypeURL, allowThirdPartyAppUninstall: true)
        XCTAssertTrue(SafeCleaner.isEligibleForAdminElevation(weTypeURL))
        let script = try await cleaner.buildElevatedRemovalScript(urls: [weTypeURL], mode: .moveToTrash)
        XCTAssertTrue(script.contains("'/Library/Input Methods/WeType.app'"))

        // WeType MatchRules must match all WeType artifacts while NEVER touching WeChat main app!
        let weTypeApp = InstalledAppItem(
            id: weTypeURL.path,
            name: "微信输入法",
            bundleID: "com.tencent.inputmethod.wetype",
            version: "3.0.5",
            appPath: weTypeURL.path,
            appSizeBytes: 50_000_000,
            teamID: "5A4RE8SF68",
            lastUsedDate: nil,
            isRunning: true,
            artifacts: [],
            isScanningArtifacts: false
        )
        XCTAssertTrue(weTypeApp.isInputMethod)

        let rules = AppUninstaller.MatchRules(
            app: weTypeApp,
            otherInstalledBundleIDs: ["com.tencent.xinwechat"],
            hasSameTeamSibling: true
        )

        // Expected WeType matches
        XCTAssertTrue(rules.matches(entryName: "WeType", allowPrefix: false))
        XCTAssertTrue(rules.matches(entryName: "com.tencent.inputmethod.wetype", allowPrefix: true))
        XCTAssertTrue(rules.matches(entryName: "com.tencent.inputmethod.wetype.FinderSync", allowPrefix: true))
        XCTAssertTrue(rules.matches(entryName: "com.tencent.wetype.InstallerApp", allowPrefix: true))
        XCTAssertTrue(rules.matches(entryName: "com.tencent.WeTypeSettings.plist", allowPrefix: true))

        // Critical: MUST NOT touch WeChat main app or WeChat group container!
        XCTAssertFalse(rules.matches(entryName: "com.tencent.xinWeChat", allowPrefix: true))
        XCTAssertFalse(rules.matches(entryName: "WeChat", allowPrefix: false))
        XCTAssertFalse(rules.matchesGroupContainer("5A4RE8SF68.com.tencent.xinWeChat"))
    }
}
