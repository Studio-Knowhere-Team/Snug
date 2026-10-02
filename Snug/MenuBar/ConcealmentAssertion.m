#import "ConcealmentAssertion.h"
#import <dlfcn.h>

#if !__has_feature(objc_arc)
#error "ConcealmentAssertion.m must be compiled with ARC"
#endif

// The private interfaces, declared as protocols so nothing links against
// classes that only exist at runtime. Signatures measured on 27.0 (26A428):
// both initialiser arguments must be NSArrays (the framework indexes them).

@protocol SnugMBConfiguration <NSObject>
- (instancetype)initWithAllowedSystemItems:(NSArray<NSNumber *> *)systemItems
                  allowedBundleIdentifiers:(NSArray<NSString *> *)bundleIdentifiers;
@end

@protocol SnugMBAssertion <NSObject>
- (void)activateWithConfiguration:(id)configuration
                completionHandler:(void (^)(NSError * _Nullable error))completionHandler;
- (void)invalidate;
@end

static const char *const kFrameworkPath =
    "/System/Library/PrivateFrameworks/MenuBarClientCore.framework/MenuBarClientCore";

static Class sConfigurationClass;
static Class sAssertionClass;

static BOOL ResolvePrivateClasses(void) {
    static BOOL resolved;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        if (dlopen(kFrameworkPath, RTLD_NOW | RTLD_LOCAL) == NULL) return;
        Class configuration = NSClassFromString(@"MBAssessmentModeConfiguration");
        Class assertion = NSClassFromString(@"MBAssessmentModeAssertion");
        if (![configuration instancesRespondToSelector:@selector(initWithAllowedSystemItems:allowedBundleIdentifiers:)]
            || ![assertion instancesRespondToSelector:@selector(activateWithConfiguration:completionHandler:)]
            || ![assertion instancesRespondToSelector:@selector(invalidate)]) {
            return;
        }
        sConfigurationClass = configuration;
        sAssertionClass = assertion;
        resolved = YES;
    });
    return resolved;
}

@implementation SnugConcealmentAssertion {
    id<SnugMBConfiguration> _configuration;
    id<SnugMBAssertion> _assertion;
}

+ (BOOL)isAvailable {
    return ResolvePrivateClasses();
}

- (nullable instancetype)initWithAllowedSystemItems:(NSArray<NSNumber *> *)systemItems
                           allowedBundleIdentifiers:(NSArray<NSString *> *)bundleIdentifiers {
    if (!ResolvePrivateClasses()) return nil;
    self = [super init];
    if (self == nil) return nil;
    _configuration = [[sConfigurationClass alloc] initWithAllowedSystemItems:[systemItems copy]
                                                    allowedBundleIdentifiers:[bundleIdentifiers copy]];
    _assertion = [[sAssertionClass alloc] init];
    if (_configuration == nil || _assertion == nil) return nil;
    return self;
}

- (void)activateWithCompletionHandler:(void (^)(NSError * _Nullable))completionHandler {
    [_assertion activateWithConfiguration:_configuration completionHandler:completionHandler];
}

- (void)invalidate {
    [_assertion invalidate];
}

@end
