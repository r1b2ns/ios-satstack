import XCTest
@testable import SatStack

/// Covers the network configuration shared by the app and the widget extension: the
/// URLs built for each network, the Info.plist values they are read from, and that the
/// widget embedded in this build reads the same network as the app.
final class NetworkConfigTests: XCTestCase {

    // MARK: - Fixtures

    private static let txId = "15e10745f15593a899cef391191bdd3d7c12412cc4696b7bcb669d0feadc8521"

    /// The Info.plist values of a Debug build (Configs/Debug.xcconfig).
    private static let debugInfo: [String: Any] = [
        "BDKNetwork": "signet",
        "BDKMempoolBase": "mempool.space/signet"
    ]

    /// The Info.plist values of a Release build (Configs/Release.xcconfig).
    private static let releaseInfo: [String: Any] = [
        "BDKNetwork": "bitcoin",
        "BDKMempoolBase": "mempool.space"
    ]

    // MARK: - Debug (signet)

    func test_debugValues_resolveSignetURLs() {
        let sut = NetworkSettings(infoDictionary: Self.debugInfo)

        XCTAssertFalse(sut.isMainnet)
        XCTAssertEqual(sut.networkName, "signet")
        XCTAssertEqual(sut.esploraURL, "https://mempool.space/signet/api")
        XCTAssertEqual(sut.mempoolExplorerURL, "https://mempool.space/signet")
        XCTAssertEqual(sut.transactionURL(txid: Self.txId)?.absoluteString, "https://mempool.space/signet/tx/\(Self.txId)")
    }

    func test_debugValues_resolveSignetWidgetEndpoints() {
        let sut = NetworkSettings(infoDictionary: Self.debugInfo)

        XCTAssertEqual(sut.recommendedFeesURL?.absoluteString, "https://mempool.space/signet/api/v1/fees/recommended")
        XCTAssertEqual(sut.difficultyAdjustmentURL?.absoluteString, "https://mempool.space/signet/api/v1/difficulty-adjustment")
        XCTAssertEqual(sut.pricesURL?.absoluteString, "https://mempool.space/signet/api/v1/prices")
    }

    // MARK: - Release (mainnet)

    func test_releaseValues_resolveMainnetURLs() {
        let sut = NetworkSettings(infoDictionary: Self.releaseInfo)

        XCTAssertTrue(sut.isMainnet)
        XCTAssertEqual(sut.networkName, "mainnet")
        XCTAssertEqual(sut.esploraURL, "https://mempool.space/api")
        XCTAssertEqual(sut.mempoolExplorerURL, "https://mempool.space")
        XCTAssertEqual(sut.transactionURL(txid: Self.txId)?.absoluteString, "https://mempool.space/tx/\(Self.txId)")
    }

    func test_releaseValues_resolveMainnetWidgetEndpoints() {
        let sut = NetworkSettings(infoDictionary: Self.releaseInfo)

        XCTAssertEqual(sut.recommendedFeesURL?.absoluteString, "https://mempool.space/api/v1/fees/recommended")
        XCTAssertEqual(sut.difficultyAdjustmentURL?.absoluteString, "https://mempool.space/api/v1/difficulty-adjustment")
        XCTAssertEqual(sut.pricesURL?.absoluteString, "https://mempool.space/api/v1/prices")
    }

    // MARK: - Info.plist parsing

    func test_networkName_acceptsMainnetAliasesInAnyCase() {
        for value in ["bitcoin", "Bitcoin", "mainnet", "MAINNET"] {
            XCTAssertTrue(NetworkSettings(infoDictionary: ["BDKNetwork": value]).isMainnet, value)
        }
        for value in ["signet", "testnet", "regtest", "unknown"] {
            XCTAssertFalse(NetworkSettings(infoDictionary: ["BDKNetwork": value]).isMainnet, value)
        }
    }

    func test_missingValues_fallBackToSignet() {
        for info in [nil, [:], ["BDKNetwork": "", "BDKMempoolBase": ""]] as [[String: Any]?] {
            let sut = NetworkSettings(infoDictionary: info)

            XCTAssertEqual(sut, NetworkSettings(isMainnet: false, mempoolBase: "mempool.space/signet"), "\(String(describing: info))")
        }
    }

    func test_missingMempoolBase_usesTheDefaultHostOfTheNetwork() {
        XCTAssertEqual(NetworkSettings(infoDictionary: ["BDKNetwork": "bitcoin"]).mempoolBase, "mempool.space")
        XCTAssertEqual(NetworkSettings(infoDictionary: ["BDKNetwork": "signet"]).mempoolBase, "mempool.space/signet")
    }

    func test_customMempoolBase_isUsedForEveryURL() {
        let sut = NetworkSettings(infoDictionary: ["BDKNetwork": "signet", "BDKMempoolBase": "mempool.example.com/signet"])

        XCTAssertEqual(sut.esploraURL, "https://mempool.example.com/signet/api")
        XCTAssertEqual(sut.pricesURL?.absoluteString, "https://mempool.example.com/signet/api/v1/prices")
    }

    // MARK: - This build

    /// The tests run in Debug, which uses signet.
    func test_debugBuild_usesSignet() {
        XCTAssertEqual(NetworkConfig.current, NetworkSettings(infoDictionary: Self.debugInfo))
        XCTAssertEqual(NetworkConfig.networkName, "signet")
        XCTAssertEqual(NetworkConfig.esploraURL, "https://mempool.space/signet/api")
    }

    /// The widget extension embedded in the app reads its own Info.plist: it must have
    /// the same network keys and values as the app's, or the widgets would show data
    /// from another network than the one the app writes to the App Group.
    func test_embeddedWidget_usesTheSameNetworkAsTheApp() throws {
        let pluginsURL = try XCTUnwrap(Bundle.main.builtInPlugInsURL)
        let widgetBundle = try XCTUnwrap(Bundle(url: pluginsURL.appendingPathComponent("SatStackWidget.appex")))
        let widgetInfo = try XCTUnwrap(widgetBundle.infoDictionary)
        let appInfo = try XCTUnwrap(Bundle.main.infoDictionary)

        for key in [NetworkConfig.InfoPlistKey.network, NetworkConfig.InfoPlistKey.mempoolBase] {
            let widgetValue = try XCTUnwrap(widgetInfo[key] as? String, "The widget's Info.plist has no \(key)")
            XCTAssertFalse(widgetValue.isEmpty, key)
            XCTAssertEqual(widgetValue, appInfo[key] as? String, key)
        }
        XCTAssertEqual(NetworkSettings(infoDictionary: widgetInfo), NetworkConfig.current)
    }
}
