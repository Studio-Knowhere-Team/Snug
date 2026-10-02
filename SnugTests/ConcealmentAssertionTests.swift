import XCTest
@testable import Snug

final class ConcealmentAssertionTests: XCTestCase {

    /// Creating an assertion without activating it touches nothing on
    /// screen, so this checks the private framework still has the shape the
    /// bridge expects. A failure here after an OS update means the
    /// concealment mechanism has moved, not that the menu bar broke.
    func testBridgeResolvesPrivateFramework() throws {
        guard #available(macOS 27, *) else {
            throw XCTSkip("Menu bar concealment exists on macOS 27 and later")
        }
        XCTAssertTrue(ConcealmentAssertion.isAvailable)
        XCTAssertNotNil(ConcealmentAssertion(allowedSystemItems: [0],
                                             allowedBundleIdentifiers: ["com.example.test"]))
    }
}
