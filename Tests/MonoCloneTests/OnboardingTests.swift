import XCTest
@testable import MonoClone

final class OnboardingTests: XCTestCase {
    func testShownOnceThenHidden() {
        let defaults = UserDefaults(suiteName: "onboarding-test-" + UUID().uuidString)!
        XCTAssertTrue(Onboarding.shouldShow(defaults))
        Onboarding.markSeen(defaults)
        XCTAssertFalse(Onboarding.shouldShow(defaults))
    }
    func testThreeSteps() { XCTAssertEqual(Onboarding.steps.map(\.id), [1, 2, 3]) }
}
