import XCTest
@testable import SatStack

/// Exercises the real Keychain under a service name unique to each test run.
final class KeychainStorableTests: XCTestCase {

    // MARK: - SUT

    private var sut: KeychainStorable!
    private let key = "wallet.mnemonic.test"

    // MARK: - Setup

    override func setUp() {
        super.setUp()
        sut = KeychainStorable(service: "KeychainStorableTests.\(UUID().uuidString)")
    }

    override func tearDown() {
        try? sut.removeObject(forKey: key)
        sut = nil
        super.tearDown()
    }

    // MARK: - Tests

    func test_string_missingItem_returnsNil() throws {
        XCTAssertNil(try sut.string(forKey: key))
    }

    func test_set_thenRead_returnsValue() throws {
        try sut.set("abandon ability able", forKey: key)

        XCTAssertEqual(try sut.string(forKey: key), "abandon ability able")
    }

    func test_set_existingItem_replacesValue() throws {
        try sut.set("first", forKey: key)
        try sut.set("second", forKey: key)

        XCTAssertEqual(try sut.string(forKey: key), "second")
    }

    func test_removeObject_deletesValue() throws {
        try sut.set("value", forKey: key)

        try sut.removeObject(forKey: key)

        XCTAssertNil(try sut.string(forKey: key))
    }

    func test_removeObject_missingItem_doesNotThrow() {
        XCTAssertNoThrow(try sut.removeObject(forKey: key))
    }

    func test_keysWithPrefix_listsOnlyMatchingKeysOfThisService() throws {
        let other = KeychainStorable(service: "KeychainStorableTests.other.\(UUID().uuidString)")
        defer {
            try? sut.removeObject(forKey: "wallet.descriptor.test")
            try? sut.removeObject(forKey: "unrelated.test")
            try? other.removeObject(forKey: "wallet.mnemonic.other")
        }
        try sut.set("seed", forKey: key)
        try sut.set("tpub", forKey: "wallet.descriptor.test")
        try sut.set("value", forKey: "unrelated.test")
        try other.set("seed", forKey: "wallet.mnemonic.other")

        XCTAssertEqual(try sut.keys(withPrefix: "wallet.mnemonic."), [key])
        XCTAssertEqual(try sut.keys(withPrefix: "wallet.").sorted(), ["wallet.descriptor.test", key].sorted())
        XCTAssertEqual(try sut.keys(withPrefix: "nothing."), [])
    }
}
