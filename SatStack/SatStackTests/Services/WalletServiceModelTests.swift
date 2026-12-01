import BitcoinDevKit
import XCTest
@testable import SatStack

/// Covers wallet-service code that runs without a BDK sync: the error messages shown
/// to the user, the wallet transaction model, and the script inspectors that report
/// sync progress.
final class WalletServiceModelTests: XCTestCase {

    // MARK: - WalletImportError

    private static let importErrors: [WalletImportError] = [
        .invalidAddress, .addressForOtherNetwork, .invalidExtendedKey, .extendedKeyForOtherNetwork,
        .seedWordCount(13), .unknownSeedWord(position: 7), .invalidSeedChecksum, .invalidSeedPhrase
    ]

    func test_importError_everyCaseHasItsOwnMessage() {
        let messages = Self.importErrors.compactMap(\.errorDescription)

        XCTAssertEqual(messages.count, Self.importErrors.count)
        XCTAssertFalse(messages.contains(where: \.isEmpty))
        XCTAssertEqual(Set(messages).count, messages.count, "Each problem tells the user something different")
    }

    func test_importError_namesTheNetworkOfTheBuild() {
        for error in [WalletImportError.addressForOtherNetwork, .extendedKeyForOtherNetwork] {
            XCTAssertTrue(error.errorDescription?.contains(NetworkConfig.networkName) ?? false, "\(error)")
        }
    }

    func test_importError_includesTheWordCountAndPosition() {
        XCTAssertTrue(WalletImportError.seedWordCount(13).errorDescription?.contains("13") ?? false)
        XCTAssertTrue(WalletImportError.unknownSeedWord(position: 7).errorDescription?.contains("7") ?? false)
    }

    // MARK: - WalletServiceError

    func test_serviceError_includesTheDetails() {
        XCTAssertEqual(WalletServiceError.invalidImportSource("Bad input").errorDescription, "Bad input")
        XCTAssertTrue(WalletServiceError.broadcastFailed("timeout").errorDescription?.contains("timeout") ?? false)
        XCTAssertTrue(WalletServiceError.walletDatabaseUnavailable("locked").errorDescription?.contains("locked") ?? false)
        XCTAssertTrue(WalletServiceError.unknown("boom").errorDescription?.contains("boom") ?? false)

        // The amounts are grouped by the region of the device ("12,345" or "12.345"),
        // so only their digits are compared.
        let insufficient = WalletServiceError.insufficientFunds(neededSats: 12_345, availableSats: 678).errorDescription ?? ""
        XCTAssertEqual(insufficient.filter(\.isNumber), "12345678", insufficient)
    }

    func test_serviceError_fixedMessagesAreDistinct() {
        let messages = [WalletServiceError.backupUnavailable, .amountBelowDustLimit, .staleTransaction]
            .compactMap(\.errorDescription)

        XCTAssertEqual(Set(messages).count, 3)
        XCTAssertFalse(messages.contains(where: \.isEmpty))
    }

    // MARK: - WalletTransaction

    private static func transaction(valueBTC: Double, date: Date = .now) -> WalletTransaction {
        WalletTransaction(id: UUID(), address: "txid", valueBTC: valueBTC, date: date, isConfirmed: true)
    }

    func test_transaction_receivedOrSentFollowsTheSign() {
        XCTAssertTrue(Self.transaction(valueBTC: 0.0021).isReceived)
        XCTAssertTrue(Self.transaction(valueBTC: 0).isReceived)
        XCTAssertFalse(Self.transaction(valueBTC: -0.00067).isReceived)
    }

    func test_transaction_formattedValue_receivedHasAPlusSignAndFiveDecimals() {
        XCTAssertEqual(Self.transaction(valueBTC: 0.0021).formattedValue, "+₿ 0.00210")
        XCTAssertEqual(Self.transaction(valueBTC: 0).formattedValue, "+₿ 0.00000")
    }

    func test_transaction_formattedValue_sentKeepsItsMinusSignAfterTheSymbol() {
        XCTAssertEqual(Self.transaction(valueBTC: -0.00067).formattedValue, "₿ -0.00067")
    }

    func test_transaction_relativeDate_isRelativeToNow() {
        let recent = Self.transaction(valueBTC: 1, date: .now.addingTimeInterval(-2 * 3_600)).relativeDate
        let older = Self.transaction(valueBTC: 1, date: .now.addingTimeInterval(-3 * 86_400)).relativeDate

        XCTAssertFalse(recent.isEmpty)
        XCTAssertNotEqual(recent, older)
    }

    // MARK: - Script inspectors

    /// Collects progress callbacks from any thread.
    private final class ProgressRecorder: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [[UInt64]] = []

        func record(_ value: UInt64...) { lock.withLock { values.append(value) } }
        var recorded: [[UInt64]] { lock.withLock { values } }
    }

    private static let script = Script(rawOutputScript: Data([0x00, 0x14] + [UInt8](repeating: 0xAB, count: 20)))

    func test_fullScanInspector_countsEveryInspectedScript() async {
        let recorder = ProgressRecorder()
        let sut = WalletFullScanScriptInspector { recorder.record($0) }

        for index in 0..<3 {
            await sut.inspect(keychain: .external, index: UInt32(index), script: Self.script)
        }

        XCTAssertEqual(recorder.recorded, [[1], [2], [3]])
    }

    func test_syncInspector_manyScripts_reportsEachOneAtOnce() async {
        let recorder = ProgressRecorder()
        let sut = WalletSyncScriptInspector { recorder.record($0, $1) }

        for _ in 0..<3 {
            await sut.inspect(script: Self.script, total: 25)
        }

        XCTAssertEqual(recorder.recorded, [[1, 25], [2, 25], [3, 25]])
    }

    func test_syncInspector_fewScripts_reportsProgressAfterAShortDelay() async throws {
        let recorder = ProgressRecorder()
        let sut = WalletSyncScriptInspector { recorder.record($0, $1) }

        await sut.inspect(script: Self.script, total: 2)
        await sut.inspect(script: Self.script, total: 2)

        XCTAssertTrue(recorder.recorded.isEmpty, "Small wallets report after a delay, so progress stays visible")

        let deadline = Date().addingTimeInterval(5)
        while recorder.recorded.count < 2, Date() < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }

        XCTAssertEqual(Set(recorder.recorded), [[1, 2], [2, 2]], "Each report keeps the count it was made with")
    }
}
