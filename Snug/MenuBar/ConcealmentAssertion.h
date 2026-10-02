#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// ARC-correct wrapper over macOS 27's private assessment-mode assertion in
/// `MenuBarClientCore.framework` (`MBAssessmentModeConfiguration` and
/// `MBAssessmentModeAssertion`). See `MenuBarConcealment` for the contract.
///
/// Written in Objective-C so alloc/init, the completion block and
/// `-invalidate` compile as real message sends under ARC's ownership rules.
/// Driving them from Swift through `perform(_:)` only balanced retains
/// because those initialisers happen to return `self`.
///
/// Every class and selector is resolved at runtime. When the framework is
/// missing or has changed shape, `isAvailable` is NO and init returns nil.
NS_SWIFT_NAME(ConcealmentAssertion)
@interface SnugConcealmentAssertion : NSObject

/// Whether the private classes exist and respond to the expected selectors.
@property (class, readonly, getter=isAvailable) BOOL available;

/// Prepares (does not activate) an assertion allowing exactly these system
/// item IDs and bundle identifiers. Nil when the facility is unavailable.
- (nullable instancetype)initWithAllowedSystemItems:(NSArray<NSNumber *> *)systemItems
                           allowedBundleIdentifiers:(NSArray<NSString *> *)bundleIdentifiers
    NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;

/// Ask MenuBarAgent to conceal every app not on the allowlist. The handler
/// receives nil on success. Measured: it can run synchronously, before this
/// method returns, and otherwise runs on the framework's private XPC queue.
///
/// NS_SWIFT_SENDABLE is load-bearing: without it, a Swift closure written in
/// a @MainActor context is inferred main-actor-isolated, and Swift 6 traps
/// when the framework calls it from its own queue.
- (void)activateWithCompletionHandler:(void (NS_SWIFT_SENDABLE ^)(NSError * _Nullable error))completionHandler
    NS_SWIFT_DISABLE_ASYNC;

/// Release the assertion so MenuBarAgent restores the bar.
- (void)invalidate;

@end

NS_ASSUME_NONNULL_END
