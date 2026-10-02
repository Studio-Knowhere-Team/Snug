import XCTest
@testable import Snug

final class UsageTextTests: XCTestCase {

    /// The Focus placement hint describes macOS 27's concealment, so it must
    /// appear exactly when that hiding model is in use.
    func testFocusTipOnlyWithConcealment() {
        XCTAssertEqual(UsageText.focusPlacementTip != nil, UsageText.usesConcealment)
    }
}
