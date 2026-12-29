import AppKit
import XCTest
@testable import CatCursor

final class CatCursorTests: XCTestCase {
    func testRemoteInputDetectionAndLocalHandoff() {
        XCTAssertTrue(RemoteInput.isRemote("UURemoteServer"))
        XCTAssertTrue(RemoteInput.isRemote("rustdesk"))
        XCTAssertTrue(RemoteInput.isRemote("ToDesk_Service"))
        XCTAssertTrue(RemoteInput.isRemote("ScreenSharingAgent"))
        XCTAssertFalse(RemoteInput.isRemote("WindowServer"))
        XCTAssertFalse(RemoteInput.isRemote("Finder"))

        var remote = RemoteInput()
        XCTAssertTrue(remote.awaitingInput)
        XCTAssertFalse(remote.active)

        remote.input(remote: true, local: false, now: 10.0)
        XCTAssertFalse(remote.awaitingInput)
        XCTAssertTrue(remote.active)

        // Immediate local jitter within 0.5s should not drop remote compatibility mode
        remote.input(remote: false, local: true, now: 10.3)
        XCTAssertTrue(remote.active)

        // Physical local input after 0.5s cleanly hands control back
        remote.input(remote: false, local: true, now: 10.7)
        XCTAssertFalse(remote.active)
    }

    func testPetCatalogAndSoundResourcesComplete() {
        XCTAssertEqual(Pet.all.count, 8)
        let keys = Set(Pet.all.map(\.key))
        XCTAssertEqual(keys.count, 8)
        for pet in Pet.all {
            for idx in 1...pet.count {
                XCTAssertNotNil(
                    CatCursorResources.url(
                        forResource: "\(pet.up)\(idx)",
                        withExtension: "mp3",
                        subdirectory: "Sounds"
                    ),
                    "Missing up sound \(pet.up)\(idx).mp3"
                )
            }
            for idx in 1...2 {
                XCTAssertNotNil(
                    CatCursorResources.url(
                        forResource: "\(pet.down)\(idx)",
                        withExtension: "mp3",
                        subdirectory: "Sounds"
                    ),
                    "Missing down sound \(pet.down)\(idx).mp3"
                )
            }
            XCTAssertNotNil(
                CatCursorResources.url(
                    forResource: pet.happy,
                    withExtension: "mp3",
                    subdirectory: "Sounds"
                ),
                "Missing happy sound \(pet.happy).mp3"
            )
        }
    }

    func testMotionEngineGeneratesValidVectorCommandsForAllPets() throws {
        let motion = Motion()
        for pet in Pet.all {
            motion.reset()
            let (petCmds, ballCmds) = try motion.next([
                1000.0, 1.0 / 60.0, 420.0, 360.0, 1440.0, 900.0,
                pet.key, 0.78, "drag", 0.0, 0.0
            ])
            XCTAssertGreaterThan(petCmds.count, 10, "Expected vector commands for \(pet.key)")
            XCTAssertGreaterThan(ballCmds.count, 5, "Expected yarn ball commands during drag for \(pet.key)")
        }
    }

    func testMotionEngineSupportsMultiMonitorDesktopWithoutReset() throws {
        let motion = Motion()
        // Unified 3-monitor desktop (5120 x 2422): walk smoothly across display seam without reset
        let (firstPet, _) = try motion.next([
            1000.0, 1.0 / 60.0, 2700.0, 1450.0, 5120.0, 2422.0,
            "black", 0.78, "", 0.0, 0.0,
            2632.0, 1440.0, 4144.0, 2422.0
        ])
        let (secondPet, _) = try motion.next([
            1016.0, 1.0 / 60.0, 2700.0, 1420.0, 5120.0, 2422.0,
            "black", 0.78, "", 0.0, 0.0,
            2560.0, 0.0, 5120.0, 1440.0
        ])
        XCTAssertGreaterThan(firstPet.count, 10)
        XCTAssertGreaterThan(secondPet.count, 10)
        // Pet smoothly chases upward rather than teleporting on cross-display transition
        XCTAssertLessThan(abs(secondPet[2] - firstPet[2]), 35.0)
    }

    func testMultiMonitorOverlayClampingPreservesExactVisualPosition() {
        let builtIn = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let extRight = CGRect(x: -72, y: 982, width: 2560, height: 1440)
        let extLeft = CGRect(x: -2632, y: 982, width: 2560, height: 1440)
        let panelSize = CGSize(width: 300, height: 300)

        // Pet near top shared seam of Built-in (y = 970, only 12pt below extRight at y = 982)
        let petAnchor = CGPoint(x: 400, y: 970)
        let idealOrigin = CGPoint(x: petAnchor.x - 150, y: petAnchor.y - 110)
        let placement = ScreenGeometry.clampOverlay(
            idealOrigin: idealOrigin,
            windowSize: panelSize,
            within: builtIn
        )
        let clampedFrame = CGRect(origin: placement.windowOrigin, size: panelSize)
        XCTAssertTrue(builtIn.contains(clampedFrame), "Panel must stay strictly inside Built-in to avoid Separate Spaces clipping")
        XCTAssertFalse(clampedFrame.intersects(extRight), "Panel must not protrude into upper external display")

        // Verify flipped Drawing coordinates still project anchor (150, 190) to exact global point (400, 970)
        let renderedGlobalX = placement.windowOrigin.x + (150 + placement.flippedOffset.x)
        let renderedGlobalY = placement.windowOrigin.y + (300 - (190 + placement.flippedOffset.y))
        XCTAssertEqual(renderedGlobalX, petAnchor.x, accuracy: 0.001)
        XCTAssertEqual(renderedGlobalY, petAnchor.y, accuracy: 0.001)

        // Pet near left shared seam between extRight and extLeft (x = -65, 7pt inside extRight)
        let leftEdgeAnchor = CGPoint(x: -65, y: 1200)
        let leftPlacement = ScreenGeometry.clampOverlay(
            idealOrigin: CGPoint(x: leftEdgeAnchor.x - 150, y: leftEdgeAnchor.y - 110),
            windowSize: panelSize,
            within: extRight
        )
        let leftFrame = CGRect(origin: leftPlacement.windowOrigin, size: panelSize)
        XCTAssertTrue(extRight.contains(leftFrame))
        XCTAssertFalse(leftFrame.intersects(extLeft))
        XCTAssertEqual(leftPlacement.windowOrigin.x + 150 + leftPlacement.flippedOffset.x, leftEdgeAnchor.x, accuracy: 0.001)
        XCTAssertEqual(leftPlacement.windowOrigin.y + (300 - (190 + leftPlacement.flippedOffset.y)), leftEdgeAnchor.y, accuracy: 0.001)

        // Laser dot (24x24) clamped at outer top-right corner preserves exact hotspot in unflipped coords
        let dotSize = CGSize(width: 24, height: 24)
        let cornerCursor = CGPoint(x: 2486, y: 2420)
        let dotPlacement = ScreenGeometry.clampOverlay(
            idealOrigin: CGPoint(x: cornerCursor.x - 12, y: cornerCursor.y - 12),
            windowSize: dotSize,
            within: extRight
        )
        XCTAssertTrue(extRight.contains(CGRect(origin: dotPlacement.windowOrigin, size: dotSize)))
        XCTAssertEqual(dotPlacement.windowOrigin.x + 12 + dotPlacement.unflippedOffset.x, cornerCursor.x, accuracy: 0.001)
        XCTAssertEqual(dotPlacement.windowOrigin.y + 12 + dotPlacement.unflippedOffset.y, cornerCursor.y, accuracy: 0.001)
    }

    func testMultiMonitorScreenResolutionHysteresisAndOuterEdges() {
        let builtIn = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let extRight = CGRect(x: -72, y: 982, width: 2560, height: 1440)
        let extLeft = CGRect(x: -2632, y: 982, width: 2560, height: 1440)
        let screens = [builtIn, extRight, extLeft]

        // 4pt past seam stays on current display under 6pt hysteresis (prevents 1px border flicker)
        let nearSeam = ScreenGeometry.resolveScreen(
            for: CGPoint(x: -76, y: 1200),
            current: extRight,
            screens: screens,
            hysteresis: 6
        )
        XCTAssertEqual(nearSeam, extRight)

        // 10pt past seam cleanly transitions to extLeft
        let crossedSeam = ScreenGeometry.resolveScreen(
            for: CGPoint(x: -82, y: 1200),
            current: extRight,
            screens: screens,
            hysteresis: 6
        )
        XCTAssertEqual(crossedSeam, extLeft)

        // Inclusive outer max edges resolve to extRight (never jump to Built-in)
        XCTAssertEqual(
            ScreenGeometry.resolveScreen(for: CGPoint(x: 2488, y: 1500), current: nil, screens: screens),
            extRight
        )
        XCTAssertEqual(
            ScreenGeometry.resolveScreen(for: CGPoint(x: 1000, y: 2422), current: nil, screens: screens),
            extRight
        )

        // Dead corner below extLeft resolves cleanly to nearest display
        let deadCorner = ScreenGeometry.resolveScreen(
            for: CGPoint(x: -100, y: 950),
            current: nil,
            screens: screens
        )
        XCTAssertEqual(deadCorner, extLeft)
    }

    @MainActor
    func testDrawingHandlesTruncatedAndNonFiniteCommandsSafely() {
        let view = Drawing(frame: NSRect(x: 0, y: 0, width: 300, height: 300))
        // Truncated opcode 6 (needs 6 args, only 2 present) + NaN coordinate
        view.commands = [10, 150, 190, 0, 0, 8, Double.nan, Double.infinity, 6, 1, 0]
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 300,
            pixelsHigh: 300,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )!
        let ctx = NSGraphicsContext(bitmapImageRep: bitmap)!.cgContext
        view.render(ctx)
        XCTAssertTrue(true)
    }

    func testUpdaterSelfSignedIdentityDiscovery() {
        let secOut = """
        Policy: Code Signing
          Matching identities
          1) 05325779A6A85D2CC3D54E36DCCA010BAE7607A4 "Expired Cert" (CSSMERR_TP_CERT_EXPIRED)
          2) B3710B7FF71DC4A7E6230A8F6E7C469FCD1C8A1A "MacTools Local Signer" (CSSMERR_TP_NOT_TRUSTED)
             2 identities found
        """
        let valid = MacToolsUpdater.parseValidSigningIdentities(from: secOut)
        XCTAssertEqual(valid, ["MacTools Local Signer"])
        XCTAssertEqual(
            MacToolsUpdater.selectLocalSigningIdentity(currentAuthority: nil, validIdentities: valid),
            "MacTools Local Signer"
        )
        XCTAssertTrue(
            MacToolsUpdater.isUpdateNewer(
                localVersion: "1.4.1",
                localBuild: 2,
                remoteVersion: "1.4.2",
                remoteBuild: 3
            )
        )
        XCTAssertFalse(
            MacToolsUpdater.isUpdateNewer(
                localVersion: "1.4.2",
                localBuild: 3,
                remoteVersion: "1.4.2",
                remoteBuild: 3
            )
        )
    }
}
