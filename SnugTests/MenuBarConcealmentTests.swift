import XCTest
@testable import Snug

final class MenuBarConcealmentTests: XCTestCase {

    /// Measured on 27.0: MenuBarAgent honours the allowlist only for apps in
    /// /Applications (see `MenuBarConcealment.allowlistHonoured(forAppAt:)`).
    func testAllowlistHonouredOnlyInMainApplicationsFolder() {
        func honoured(_ path: String) -> Bool {
            MenuBarConcealment.allowlistHonoured(forAppAt: URL(fileURLWithPath: path))
        }
        XCTAssertTrue(honoured("/Applications/Rectangle.app"))
        XCTAssertTrue(honoured("/Applications/Foo.app/Contents/Library/LoginItems/FooHelper.app"))
        XCTAssertTrue(honoured("/System/Library/CoreServices/ControlCenter.app"))
        XCTAssertFalse(honoured("/Users/me/Applications/Foo.app"))
        XCTAssertFalse(honoured("/Users/me/Library/Developer/Xcode/DerivedData/Foo-abc/Build/Products/Debug/Foo.app"))
        XCTAssertFalse(honoured("/Volumes/External/Applications/Foo.app"))
    }
}
