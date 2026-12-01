import XCTest
@testable import SatStack

final class WelcomePreferencesTests: XCTestCase {

    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUpWithError() throws {
        try super.setUpWithError()
        suiteName = "WelcomePreferencesTests.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    func test_hasSeenWelcome_isFalseOnFirstLaunch() {
        XCTAssertFalse(defaults.hasSeenWelcome)
    }

    func test_hasSeenWelcome_isStoredUnderTheExistingKey() {
        defaults.hasSeenWelcome = true

        XCTAssertTrue(defaults.bool(forKey: "hasSeenWelcome"), "Users who already saw it must not see it again")
    }

    func test_hasSeenWelcome_readsAFlagSavedByEarlierBuilds() {
        defaults.set(true, forKey: "hasSeenWelcome")

        XCTAssertTrue(defaults.hasSeenWelcome)
    }
}
