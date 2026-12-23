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
}
