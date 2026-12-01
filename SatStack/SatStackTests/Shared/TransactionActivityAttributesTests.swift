import XCTest
@testable import SatStack

/// Covers decoding of the server-driven enums and of the Live Activity
/// `content-state` that the backend pushes through APNs.
final class TransactionActivityAttributesTests: XCTestCase {

    private typealias ContentState = TransactionActivityAttributes.ContentState

    // MARK: - TransactionStatus

    func test_transactionStatus_decodesKnownValues() throws {
        let json = Data(#"["pending", "confirmed", "failed", "notFound", "unknown"]"#.utf8)

        let statuses = try JSONDecoder().decode([TransactionStatus].self, from: json)

        XCTAssertEqual(statuses, [.pending, .confirmed, .failed, .notFound, .unknown])
    }

    func test_transactionStatus_decodesUnrecognisedValueAsUnknown() throws {
        let json = Data(#"["replaced", "", "PENDING"]"#.utf8)

        let statuses = try JSONDecoder().decode([TransactionStatus].self, from: json)

        XCTAssertEqual(statuses, [.unknown, .unknown, .unknown])
    }

    func test_transactionStatus_unknownHasALabel() {
        XCTAssertFalse(TransactionStatus.unknown.label.isEmpty)
    }

    // MARK: - BlockPosition

    func test_blockPosition_decodesKnownValues() throws {
        let json = Data(#"["nextBlock", "secondBlock", "other", "unknown"]"#.utf8)

        let positions = try JSONDecoder().decode([BlockPosition].self, from: json)

        XCTAssertEqual(positions, [.nextBlock, .secondBlock, .other, .unknown])
    }

    func test_blockPosition_decodesUnrecognisedValueAsUnknown() throws {
        let json = Data(#"["thirdBlock"]"#.utf8)

        let positions = try JSONDecoder().decode([BlockPosition].self, from: json)

        XCTAssertEqual(positions, [.unknown])
    }

    // MARK: - ContentState (push payload)

    func test_contentState_unknownStatusAndBlockPosition_decodeInsteadOfThrowing() throws {
        let json = Data("""
        {
            "confirmations": 0,
            "status": "replaced",
            "txId": "abc123",
            "valueBtc": 0.29,
            "feeSats": 1200,
            "estimatedMinutes": 10,
            "senderAddress": "bc1qsender",
            "blockPosition": "thirdBlock"
        }
        """.utf8)

        let state = try JSONDecoder().decode(ContentState.self, from: json)

        XCTAssertEqual(state.status, .unknown)
        XCTAssertEqual(state.blockPosition, .unknown)
        XCTAssertEqual(state.txId, "abc123")
        XCTAssertEqual(state.valueBtc, 0.29)
        XCTAssertEqual(state.feeSats, 1200)
        XCTAssertEqual(state.estimatedMinutes, 10)
        XCTAssertEqual(state.senderAddress, "bc1qsender")
    }

    func test_contentState_missingOptionalFields_decodesThemAsNil() throws {
        let json = Data("""
        {
            "confirmations": 1,
            "status": "confirmed",
            "txId": "abc123"
        }
        """.utf8)

        let state = try JSONDecoder().decode(ContentState.self, from: json)

        XCTAssertEqual(state.confirmations, 1)
        XCTAssertEqual(state.status, .confirmed)
        XCTAssertNil(state.valueBtc)
        XCTAssertNil(state.feeSats)
        XCTAssertNil(state.estimatedMinutes)
        XCTAssertNil(state.senderAddress)
        XCTAssertNil(state.blockPosition)
    }
}
