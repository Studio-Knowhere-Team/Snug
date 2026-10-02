import Foundation

/// User-facing "how it works" copy, chosen by the hiding model the running
/// macOS uses. Shared by onboarding, Settings and the README so the three
/// never drift.
///
/// - macOS 26 and earlier: separator push. Icons left of the open circle are
///   pushed off-screen; Accessibility is optional (names in the menu).
/// - macOS 27 and later: allowlist concealment. Icons left of the circle are
///   hidden per app; Accessibility is required just to see the bar.
enum UsageText {

    static var usesConcealment: Bool {
        if #available(macOS 27, *) { return true } else { return false }
    }

    static var dragToHide: String {
        usesConcealment
            ? "Hold \u{2318} (Cmd) and drag menu bar icons to the left of the Snug circle to hide them. Works whether Snug is open or closed."
            : "Hold \u{2318} (Cmd) and drag menu bar icons to the left of the open circle to hide them."
    }

    static var toggle: String {
        usesConcealment
            ? "Click the circle to open or close Snug. Icons to its left disappear when closed and return when open."
            : "Click the icon to toggle and the circle splits open or closes shut."
    }

    static var count: String {
        usesConcealment
            ? "When closed, the filled circle shows how many icons are hidden. An app's icons hide and show together."
            : "When closed, the filled circle shows how many icons are hidden."
    }

    static var rightClick: String {
        usesConcealment
            ? "Right-click the circle to see hidden apps and open their menus. Drag an icon to the right of the circle to keep it visible."
            : "Right-click the icon to see hidden items and open their menus."
    }

    /// Where to put a Focus icon pinned to the menu bar. macOS 27 only:
    /// every concealment assertion hides Focus, and macOS brings it back a
    /// moment after the other icons, pushing anything to its left.
    static var focusPlacementTip: String? {
        usesConcealment
            ? "If you show Focus in the menu bar, hold \u{2318} (Cmd) and drag it to the far left of your menu bar icons. macOS hides it while Snug is closed and brings it back just after Snug opens, which shifts any icons to its left."
            : nil
    }

    static var accessibilityExplanation: String {
        usesConcealment
            ? "On macOS 27 the menu bar is a single surface, so Snug needs Accessibility to see which icons are in it. Hiding does not work without it."
            : "Snug uses Accessibility to read the names of your hidden icons and let you open their menus from the right-click menu."
    }

    static var accessibilityGrantedNote: String {
        usesConcealment
            ? "All set! Snug can see your menu bar icons and hide them."
            : "All set! Snug can now show the names of your hidden icons."
    }

    static var accessibilitySettingsNote: String {
        usesConcealment
            ? "Required on macOS 27 to see and hide menu bar icons."
            : "Enables showing names of hidden menu bar items when right-clicking the toggle."
    }
}
