import XCTest
@testable import Snug

final class ConcealmentLayoutTests: XCTestCase {

    private func item(_ pid: pid_t, _ bundle: String?, _ name: String, x: CGFloat, w: CGFloat = 24) -> AXExtraItem {
        AXExtraItem(ownerPID: pid, bundleID: bundle, appName: name,
                    frame: CGRect(x: x, y: 0, width: w, height: 24), title: nil)
    }

    func testItemsLeftOfBoundaryAreHidden() {
        let inv = [
            item(10, "com.a", "Alpha", x: 100),
            item(11, "com.b", "Beta", x: 300),
            item(12, "com.c", "Gamma", x: 900),
        ]
        let s = ConcealmentLayout.resolve(inventory: inv, boundaryX: 500, ownPID: 1)
        XCTAssertEqual(s.hiddenBundleIDs, ["com.a", "com.b"])
        XCTAssertEqual(s.visibleBundleIDs, ["com.c"])
        XCTAssertEqual(s.hiddenItemCount, 2)
    }

    func testAppStraddlingBoundaryStaysVisible() {
        let inv = [
            item(10, "com.a", "Alpha", x: 100),
            item(10, "com.a", "Alpha", x: 700),
            item(11, "com.b", "Beta", x: 200),
        ]
        let s = ConcealmentLayout.resolve(inventory: inv, boundaryX: 500, ownPID: 1)
        XCTAssertEqual(s.hiddenBundleIDs, ["com.b"])
        XCTAssertEqual(s.visibleBundleIDs, ["com.a"])
    }

    func testMultiItemHiddenAppCountsEveryItem() {
        let inv = [
            item(10, "com.a", "Alpha", x: 100),
            item(10, "com.a", "Alpha", x: 130),
            item(10, "com.a", "Alpha", x: 160),
        ]
        let s = ConcealmentLayout.resolve(inventory: inv, boundaryX: 500, ownPID: 1)
        XCTAssertEqual(s.hidden.count, 1)
        XCTAssertEqual(s.hiddenItemCount, 3)
    }

    func testOwnItemsAndZeroWidthAndNoBundleAreIgnored() {
        let inv = [
            item(1, "Studio-Knowhere.Snug", "Snug", x: 100),
            item(10, "com.a", "Alpha", x: 100, w: 0),
            item(11, nil, "Mystery", x: 100),
        ]
        let s = ConcealmentLayout.resolve(inventory: inv, boundaryX: 500, ownPID: 1)
        XCTAssertTrue(s.hidden.isEmpty)
        XCTAssertTrue(s.visible.isEmpty)
    }

    func testSystemAgentsAreNeverSections() {
        let inv = [
            item(20, "com.apple.MenuBarAgent", "MenuBarAgent", x: 100),
            item(21, "com.apple.controlcenter", "Control Centre", x: 100),
            item(10, "com.a", "Alpha", x: 100),
        ]
        let s = ConcealmentLayout.resolve(inventory: inv, boundaryX: 500, ownPID: 1)
        XCTAssertEqual(s.hiddenBundleIDs, ["com.a"])
        XCTAssertTrue(s.visible.isEmpty)
        let hidden = ConcealmentLayout.hiddenApps(inventory: inv, allowedBundleIDs: [], ownPID: 1)
        XCTAssertEqual(hidden.map(\.bundleID), ["com.a"])
    }

    func testHiddenSortedByName() {
        let inv = [
            item(10, "com.z", "zeta", x: 100),
            item(11, "com.a", "Alpha", x: 100),
        ]
        let s = ConcealmentLayout.resolve(inventory: inv, boundaryX: 500, ownPID: 1)
        XCTAssertEqual(s.hidden.map(\.appName), ["Alpha", "zeta"])
    }

    func testHiddenAppsWhileCollapsedUsesAllowlistNotFrames() {
        // Concealed items report stale/zero frames; only the allowlist matters.
        let inv = [
            item(10, "com.a", "Alpha", x: -5000, w: 0),
            item(11, "com.b", "Beta", x: 900),
            item(12, "com.new", "Newcomer", x: 0, w: 0),
            item(1, "Studio-Knowhere.Snug", "Snug", x: 950),
        ]
        let hidden = ConcealmentLayout.hiddenApps(
            inventory: inv, allowedBundleIDs: ["com.b", "Studio-Knowhere.Snug"], ownPID: 1)
        XCTAssertEqual(hidden.map(\.bundleID), ["com.a", "com.new"])
    }

    func testAppOutsideApplicationsIsHiddenWhicheverSide() {
        // macOS conceals an app outside /Applications under any assertion,
        // so Snug must count it as hidden even right of the toggle.
        var devBuild = item(12, "com.dev", "DevBuild", x: 900)
        devBuild.canStayVisible = false
        let inv = [item(10, "com.a", "Alpha", x: 100), devBuild, item(11, "com.b", "Beta", x: 950)]
        let s = ConcealmentLayout.resolve(inventory: inv, boundaryX: 500, ownPID: 1)
        XCTAssertEqual(s.hiddenBundleIDs, ["com.a", "com.dev"])
        XCTAssertEqual(s.visibleBundleIDs, ["com.b"])
        XCTAssertEqual(s.hidden.map(\.canStayVisible), [true, false])
    }

    func testAllowlistKeepsEverythingRunningExceptHidden() {
        let inv = [
            item(10, "com.a", "Alpha", x: 100),
            item(11, "com.b", "Beta", x: 900),
        ]
        let s = ConcealmentLayout.resolve(inventory: inv, boundaryX: 500, ownPID: 1)
        // A running app the AX walk saw nothing for (unreadable in time, or
        // no status item) is still allowed: the allowlist fails open.
        let allowed = ConcealmentLayout.allowedBundleIDs(
            running: ["com.a", "com.b", "com.apple.someSystemHost"], sections: s)
        XCTAssertEqual(allowed, ["com.b", "com.apple.someSystemHost"])
    }

    func testRescanAgreesWithCollapseCount() {
        // At collapse: Alpha hidden, Beta visible, TurnedOff has no placed
        // item (in neither section).
        let atCollapse = [
            item(10, "com.a", "Alpha", x: 100),
            item(11, "com.b", "Beta", x: 900),
            item(13, "com.off", "TurnedOff", x: 0, w: 0),
        ]
        let s = ConcealmentLayout.resolve(inventory: atCollapse, boundaryX: 500, ownPID: 1)
        XCTAssertEqual(s.hiddenItemCount, 1)
        let allowed = ConcealmentLayout.allowedBundleIDs(
            running: ["com.a", "com.b", "com.off"], sections: s)
        // A rescan with an unchanged bar gives the same answer; an app
        // launched since the collapse counts as hidden.
        let rescan = atCollapse + [item(14, "com.new", "Newcomer", x: 0, w: 0)]
        let hidden = ConcealmentLayout.hiddenApps(inventory: rescan, allowedBundleIDs: allowed, ownPID: 1)
        XCTAssertEqual(hidden.map(\.bundleID), ["com.a", "com.new"])
    }
}
