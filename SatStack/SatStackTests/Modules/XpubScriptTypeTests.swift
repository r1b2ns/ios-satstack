import XCTest
@testable import SatStack

/// Covers how the script type of a watch-only extended public key is chosen and stored.
final class XpubScriptTypeTests: XCTestCase {

    // MARK: - Prefixes

    func test_slip132Prefixes_implyTheirScriptType() {
        XCTAssertEqual(XpubScriptType.implied(byKey: "zpub6r…"), .nativeSegwit)
        XCTAssertEqual(XpubScriptType.implied(byKey: "vpub5Y…"), .nativeSegwit)
        XCTAssertEqual(XpubScriptType.implied(byKey: "ypub6W…"), .nestedSegwit)
        XCTAssertEqual(XpubScriptType.implied(byKey: "upub5E…"), .nestedSegwit)
        XCTAssertNil(XpubScriptType.implied(byKey: "xpub6C…"))
        XCTAssertNil(XpubScriptType.implied(byKey: "tpubDC…"))
    }

    func test_onlyPlainKeys_requireAChoice() {
        XCTAssertTrue(XpubScriptType.requiresChoice(forKey: "xpub6C…"))
        XCTAssertTrue(XpubScriptType.requiresChoice(forKey: "tpubDC…"))
        XCTAssertFalse(XpubScriptType.requiresChoice(forKey: "zpub6r…"))
        XCTAssertFalse(XpubScriptType.requiresChoice(forKey: "vpub5Y…"))
        XCTAssertFalse(XpubScriptType.requiresChoice(forKey: "tb1qexample"))
    }

    func test_resolved_prefersPrefixThenChoiceThenLegacy() {
        XCTAssertEqual(XpubScriptType.resolved(forKey: "zpub6r…", chosen: .taproot), .nativeSegwit)
        XCTAssertEqual(XpubScriptType.resolved(forKey: "xpub6C…", chosen: .taproot), .taproot)
        XCTAssertEqual(XpubScriptType.resolved(forKey: "xpub6C…", chosen: nil), .legacy)
        XCTAssertEqual(XpubScriptType.resolved(forKey: "tpubDC…", chosen: nil), .legacy)
    }

    func test_descriptor_wrapsKeyInScript() {
        XCTAssertEqual(XpubScriptType.nativeSegwit.descriptor(forStandardKey: "K", branch: 0), "wpkh(K/0/*)")
        XCTAssertEqual(XpubScriptType.nestedSegwit.descriptor(forStandardKey: "K", branch: 1), "sh(wpkh(K/1/*))")
        XCTAssertEqual(XpubScriptType.taproot.descriptor(forStandardKey: "K", branch: 0), "tr(K/0/*)")
        XCTAssertEqual(XpubScriptType.legacy.descriptor(forStandardKey: "K", branch: 1), "pkh(K/1/*)")
    }

    func test_importDefault_isNativeSegwit() {
        XCTAssertEqual(XpubScriptType.importDefault, .nativeSegwit)
    }

    // MARK: - Persistence

    func test_walletSavedBeforeTheChoice_decodesWithoutScriptType() throws {
        let json = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"Ledger","theme":"watchOnly","balanceBTC":0.1}"#

        let wallet = try JSONDecoder().decode(Wallet.self, from: Data(json.utf8))

        XCTAssertNil(wallet.xpubScriptType)
    }

    func test_scriptType_isPersistedButSecretsAreNot() throws {
        let wallet = Wallet(
            id: UUID(),
            name: "Ledger",
            theme: .watchOnly,
            balanceBTC: 0,
            descriptor: "xpub6C…",
            xpubScriptType: .taproot
        )

        let decoded = try JSONDecoder().decode(Wallet.self, from: try JSONEncoder().encode(wallet))

        XCTAssertEqual(decoded.xpubScriptType, .taproot)
        XCTAssertNil(decoded.descriptor)
    }
}
