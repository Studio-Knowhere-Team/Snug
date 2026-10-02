import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Either `StatusBarController` (macOS 26 and earlier: separator push) or
    /// `ConcealmentStatusBarController` (macOS 27+: allowlist concealment).
    /// The two share no supertype; the app only needs to keep one alive.
    var statusBarController: AnyObject?

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppPreferences.registerDefaults()

        // Hosted unit tests launch this app as their host; a live controller
        // would conceal the real menu bar mid-test.
        guard NSClassFromString("XCTestCase") == nil else { return }

        if #available(macOS 27, *) {
            statusBarController = ConcealmentStatusBarController()
        } else {
            statusBarController = StatusBarController()
        }

        // Show onboarding on first launch (handles AX permission request)
        if !AppPreferences.shared.hasCompletedOnboarding {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                OnboardingWindow.show()
            }
        }

        // Start Sparkle's update cycle after setup is complete
        _ = UpdaterController.shared
    }

}
