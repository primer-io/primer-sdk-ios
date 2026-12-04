//
//  TestBundleLoader.m
//
//  Copyright © 2026 Primer API Ltd. All rights reserved.
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

#import <Foundation/Foundation.h>
#import <objc/runtime.h>

@protocol PrimerBlockedRequestReporting
- (void)blockedRequestTo:(NSURL *)url;
@end

static id<PrimerBlockedRequestReporting> setup;

// Fails every request to an analytics or logs host before it leaves the machine.
@interface PrimerAnalyticsNetworkGuard : NSURLProtocol
@end

@implementation PrimerAnalyticsNetworkGuard

+ (BOOL)canInitWithRequest:(NSURLRequest *)request {
    NSString *host = request.URL.host.lowercaseString;
    return [host isEqualToString:@"data.primer.io"] || [host hasSuffix:@".data.primer.io"] || [request.URL.path hasSuffix:@"/sdk-logs"];
}

+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request {
    return request;
}

- (void)startLoading {
    [setup blockedRequestTo:self.request.URL];
    [self.client URLProtocol:self didFailWithError:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorNotConnectedToInternet userInfo:nil]];
}

- (void)stopLoading {}

@end

// Sessions made from a configuration ignore registered protocols, so the guard goes first in every new one.
static void guardConfigurations(SEL selector) {
    Method method = class_getClassMethod(NSURLSessionConfiguration.class, selector);
    NSURLSessionConfiguration *(*original)(id, SEL) = (NSURLSessionConfiguration *(*)(id, SEL))method_getImplementation(method);
    method_setImplementation(method, imp_implementationWithBlock(^(id cls) {
        NSURLSessionConfiguration *configuration = original(cls, selector);
        configuration.protocolClasses = [@[PrimerAnalyticsNetworkGuard.class] arrayByAddingObjectsFromArray:configuration.protocolClasses];
        return configuration;
    }));
}

// SPM test bundles have no Info.plist for NSPrincipalClass, and Swift can't run code when a bundle loads.
@interface PrimerTestBundleLoader : NSObject
@end

@implementation PrimerTestBundleLoader

+ (void)load {
    setup = [NSClassFromString(@"PrimerTestBundleSetup") new];
    [NSURLProtocol registerClass:PrimerAnalyticsNetworkGuard.class];
    guardConfigurations(@selector(defaultSessionConfiguration));
    guardConfigurations(@selector(ephemeralSessionConfiguration));
}

@end
