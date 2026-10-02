import AppKit
import ObjectiveC

/// macOS 27's menu-bar concealment facility, reached through the private
/// `MenuBarClientCore.framework`.
///
/// ## Why private API
///
/// macOS 27 composites the whole menu bar into one Window Server surface
/// drawn by MenuBarAgent. Per-item windows no longer exist, an oversized
/// status item is ejected from the layout instead of pushing its neighbours,
/// and the only public additions are the overflow chevron and
/// `NSStatusItem.expandedInterfaceDelegate`. Nothing public lets one app hide
/// another app's status item. The facility Apple built for exam
/// "assessment mode" does exactly that: hold an assertion naming the bundle
/// identifiers that may show items and MenuBarAgent conceals everything else,
/// reflowing the bar itself. Bartender, Thaw, BetterTouchTool and the Hidden
/// Bar / Ice ports all use it.
///
/// ## Contract (measured on 27.0, build 26A428)
///
/// - `MBAssessmentModeConfiguration -initWithAllowedSystemItems:allowedBundleIdentifiers:`
///   Both arguments must be `NSArray`s (the framework indexes into them).
///   System items are numeric IDs; unknown IDs are ignored, so `0..<64`
///   keeps every system item on any Mac. Third-party apps are allowed by
///   bundle identifier.
/// - `MBAssessmentModeAssertion -activateWithConfiguration:completionHandler:`
///   Completion receives an `NSError?`. Activation stalls MenuBarAgent for
///   100–150 ms. `-invalidate` (or process exit) restores the bar.
/// - An allowlist entry is only honoured for an app running from an
///   Applications folder. A debug build run from DerivedData conceals its
///   own status item — see `MenuBarConcealment.runsFromApplicationsFolder`.
/// - Hiding is per app: all of an app's items hide or show together.
/// - While an assertion is live, MenuBarAgent ignores clicks on the clock, so
///   Notification Center cannot be opened from the menu bar.
///
/// Every class and selector is resolved at runtime and checked before use, so
/// a macOS release that moves or removes the framework reports
/// `isAvailable == false` instead of trapping.
enum MenuBarConcealment {

    private static let frameworkPath =
        "/System/Library/PrivateFrameworks/MenuBarClientCore.framework/MenuBarClientCore"
    private static let configurationClassName = "MBAssessmentModeConfiguration"
    private static let assertionClassName = "MBAssessmentModeAssertion"
    private static let configureSelector =
        NSSelectorFromString("initWithAllowedSystemItems:allowedBundleIdentifiers:")
    private static let activateSelector =
        NSSelectorFromString("activateWithConfiguration:completionHandler:")
    private static let invalidateSelector = NSSelectorFromString("invalidate")

    /// System item IDs to keep visible. Unknown IDs are ignored by the
    /// framework, so a generous range covers items this Mac doesn't have.
    static let allowedSystemItems: [Int] = Array(0..<64)

    /// Activation timeout. MenuBarAgent normally answers within ~150 ms;
    /// three seconds of silence means the answer isn't coming.
    static let activationTimeout: Duration = .seconds(3)

    private struct Classes {
        let configuration: AnyClass
        let assertion: AnyClass
    }

    private static let classes: Classes? = {
        guard dlopen(frameworkPath, RTLD_NOW | RTLD_LOCAL) != nil,
              let configuration = NSClassFromString(configurationClassName),
              let assertion = NSClassFromString(assertionClassName),
              class_respondsToSelector(configuration, configureSelector),
              class_respondsToSelector(assertion, activateSelector),
              class_respondsToSelector(assertion, invalidateSelector)
        else { return nil }
        return Classes(configuration: configuration, assertion: assertion)
    }()

    /// Whether the concealment facility exists on this macOS.
    static var isAvailable: Bool { classes != nil }

    /// Whether the running bundle lives somewhere the allowlist is honoured.
    /// Measured: an app run from a build directory has its own item
    /// concealed by every assertion, listed or not.
    static var runsFromApplicationsFolder: Bool {
        let path = Bundle.main.bundleURL.standardizedFileURL.path
        return path.hasPrefix("/Applications/")
            || path.hasPrefix("/System/Applications/")
            || path.contains("/Applications/")
    }

    enum Failure: LocalizedError {
        case unavailable
        case rejected(String)
        case timedOut

        var errorDescription: String? {
            switch self {
            case .unavailable: return "menu bar concealment is unavailable on this macOS"
            case .rejected(let detail): return "menu bar concealment was refused: \(detail)"
            case .timedOut: return "menu bar concealment did not respond"
            }
        }
    }

    /// A live assertion. Holding it keeps the concealment up; invalidating
    /// (or deallocating without invalidating and exiting) restores the bar.
    /// Invalidate explicitly — don't rely on deinit ordering.
    final class Token: @unchecked Sendable {
        private let assertion: AnyObject
        private let lock = NSLock()
        private var invalidated = false

        fileprivate init(assertion: AnyObject) {
            self.assertion = assertion
            MenuBarConcealment.register(self)
        }

        func invalidate() {
            lock.lock()
            let alreadyDone = invalidated
            invalidated = true
            lock.unlock()
            guard !alreadyDone else { return }
            _ = assertion.perform(MenuBarConcealment.invalidateSelector)
            MenuBarConcealment.unregister(self)
        }
    }

    // MARK: Live-token registry
    //
    // Live assertions from one process combine as a union, so a single token
    // that escapes its owner keeps the bar concealed no matter what the owner
    // does afterwards. Every token registers itself on creation; callers that
    // want the bar fully restored call `invalidateAll()` rather than trusting
    // that they hold the only reference.

    private static let registryLock = NSLock()
    nonisolated(unsafe) private static var liveTokens: [ObjectIdentifier: Token] = [:]

    private static func register(_ token: Token) {
        registryLock.lock(); defer { registryLock.unlock() }
        liveTokens[ObjectIdentifier(token)] = token
    }

    private static func unregister(_ token: Token) {
        registryLock.lock(); defer { registryLock.unlock() }
        liveTokens.removeValue(forKey: ObjectIdentifier(token))
    }

    /// Number of assertions this process currently holds live.
    static var liveTokenCount: Int {
        registryLock.lock(); defer { registryLock.unlock() }
        return liveTokens.count
    }

    /// Invalidate every live assertion this process holds. Call on expand
    /// and on termination so the bar is guaranteed to be restored.
    static func invalidateAll() {
        registryLock.lock()
        let tokens = Array(liveTokens.values)
        registryLock.unlock()
        for token in tokens { token.invalidate() }
    }

    /// Activate an assertion that permits exactly `allowedBundleIDs` (plus
    /// all system items) and conceals every other app's status items.
    ///
    /// Callers should activate the NEW assertion before invalidating the old
    /// one so a section change never flashes the whole bar visible.
    @MainActor
    static func activate(allowedBundleIDs: [String]) async throws -> Token {
        guard let classes else { throw Failure.unavailable }

        let systemItems = allowedSystemItems.map { NSNumber(value: $0) } as NSArray
        let bundles = Array(Set(allowedBundleIDs)).sorted() as NSArray

        guard let configuration = (class_createInstance(classes.configuration, 0) as AnyObject?)?
                .perform(configureSelector, with: systemItems, with: bundles)?
                .takeUnretainedValue(),
              let assertion = (class_createInstance(classes.assertion, 0) as AnyObject?)?
                .perform(NSSelectorFromString("init"))?
                .takeUnretainedValue()
        else { throw Failure.unavailable }

        let pending = PendingActivation(assertion: assertion)

        let block: @convention(block) (NSError?) -> Void = { error in
            pending.finish(error: error)
        }
        let blockObject: AnyObject = unsafeBitCast(block, to: AnyObject.self)

        snugLog(" concealment: activating, allowing %d apps", bundles.count)
        _ = assertion.perform(activateSelector, with: configuration, with: blockObject)

        return try await pending.result(timeout: activationTimeout)
    }

    /// Bridges the framework's completion block to async/await, guaranteeing
    /// exactly one resumption and cleaning up the assertion on failure or
    /// timeout (a late success after a timeout is invalidated immediately).
    private final class PendingActivation: @unchecked Sendable {
        private let assertion: AnyObject
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Token, Error>?
        private var settled = false
        /// Set when the framework answers BEFORE `result(timeout:)` has
        /// attached its continuation — measured: the completion block can be
        /// invoked synchronously inside the activate call.
        private var earlyOutcome: Result<Token, Error>?

        init(assertion: AnyObject) {
            self.assertion = assertion
        }

        func finish(error: NSError?) {
            lock.lock()
            guard !settled else {
                lock.unlock()
                // Settled by timeout already; this late answer must not leave
                // a stray assertion concealing the bar.
                if error == nil { _ = assertion.perform(MenuBarConcealment.invalidateSelector) }
                return
            }
            settled = true
            let cont = continuation
            continuation = nil
            lock.unlock()

            let outcome: Result<Token, Error>
            if let error {
                _ = assertion.perform(MenuBarConcealment.invalidateSelector)
                outcome = .failure(Failure.rejected(error.localizedDescription))
            } else {
                outcome = .success(Token(assertion: assertion))
            }
            if let cont {
                cont.resume(with: outcome)
            } else {
                lock.lock(); earlyOutcome = outcome; lock.unlock()
            }
        }

        func result(timeout: Duration) async throws -> Token {
            let timeoutTask = Task {
                try await Task.sleep(for: timeout)
                self.timeOut()
            }
            defer { timeoutTask.cancel() }
            return try await withCheckedThrowingContinuation { cont in
                lock.lock()
                if settled {
                    let early = earlyOutcome
                    earlyOutcome = nil
                    lock.unlock()
                    // Answered synchronously during activation; hand that
                    // answer over instead of inventing a timeout.
                    cont.resume(with: early ?? .failure(Failure.timedOut))
                    return
                }
                continuation = cont
                lock.unlock()
            }
        }

        private func timeOut() {
            lock.lock()
            guard !settled else { lock.unlock(); return }
            settled = true
            let cont = continuation
            continuation = nil
            lock.unlock()
            _ = assertion.perform(MenuBarConcealment.invalidateSelector)
            cont?.resume(throwing: Failure.timedOut)
        }
    }
}
