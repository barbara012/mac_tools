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
                localVersion: "1.4.0",
                localBuild: 1,
                remoteVersion: "1.4.1",
                remoteBuild: 2
            )
        )
        XCTAssertFalse(
            MacToolsUpdater.isUpdateNewer(
                localVersion: "1.4.0",
                localBuild: 1,
                remoteVersion: "1.4.0",
                remoteBuild: 1
            )
        )
    }
}
