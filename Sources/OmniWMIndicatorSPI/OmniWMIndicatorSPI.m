// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

#import "OmniWMIndicatorSPI.h"

#import <dlfcn.h>
#import <unistd.h>

@interface OSLogEventLiveStore : NSObject
+ (instancetype)liveLocalStore;
- (void)prepareWithCompletionHandler:(void (^)(id _Nullable source))handler;
@end

@interface OSLogEventProxy : NSObject
- (nullable NSString *)composedMessage;
- (pid_t)processIdentifier;
- (uid_t)userIdentifier;
@end

@interface OSLogEventLiveStream : NSObject
- (instancetype)initWithLiveSource:(id)source;
- (void)setFilterPredicate:(NSPredicate *)predicate;
- (void)setEventHandler:(void (^)(OSLogEventProxy *event))handler;
- (void)setDroppedEventHandler:(dispatch_block_t)handler;
- (void)setInvalidationHandler:(dispatch_block_t)handler;
- (void)activate;
- (void)invalidate;
@end

static Class storeClass, streamClass;

static BOOL implements(Class type, NSArray<NSString *> *selectors) {
    for (NSString *selector in selectors) {
        if (![type instancesRespondToSelector:NSSelectorFromString(selector)]) { return NO; }
    }
    return type != Nil;
}

static BOOL available(void) {
    static dispatch_once_t once;
    static BOOL found;
    dispatch_once(&once, ^{
        dlopen("/System/Library/PrivateFrameworks/LoggingSupport.framework/LoggingSupport", RTLD_NOW);
        storeClass = NSClassFromString(@"OSLogEventLiveStore");
        streamClass = NSClassFromString(@"OSLogEventLiveStream");
        found = [storeClass respondsToSelector:@selector(liveLocalStore)]
            && implements(storeClass, @[@"prepareWithCompletionHandler:"])
            && implements(streamClass, @[@"initWithLiveSource:", @"setFilterPredicate:", @"setEventHandler:",
                @"setDroppedEventHandler:", @"setInvalidationHandler:", @"activate", @"invalidate"])
            && implements(NSClassFromString(@"OSLogEventProxy"),
                @[@"composedMessage", @"processIdentifier", @"userIdentifier"]);
    });
    return found;
}

@implementation OmniWMLogStream {
    dispatch_queue_t _queue;
    void (^_handler)(NSString *_Nullable, pid_t);
    OSLogEventLiveStream *_stream;
}

- (instancetype)initWithPredicate:(NSPredicate *)predicate
                            ready:(void (^)(void))ready
                          handler:(void (^)(NSString *_Nullable, pid_t))handler {
    if (!(self = [super init])) { return nil; }
    _queue = dispatch_queue_create("com.barut.OmniWM.log-stream",
        dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0));
    _handler = [handler copy];
    if (!available()) {
        dispatch_async(_queue, ^{ [self finish]; });
        return self;
    }
    __weak OmniWMLogStream *weakSelf = self;
    dispatch_queue_t queue = _queue;
    [[storeClass liveLocalStore] prepareWithCompletionHandler:^(id source) {
        dispatch_async(queue, ^{
            if ([weakSelf follow:source predicate:predicate]) { ready(); }
        });
    }];
    return self;
}

- (BOOL)follow:(id)source predicate:(NSPredicate *)predicate {
    if (_handler == nil) { return NO; }
    OSLogEventLiveStream *stream = source == nil ? nil : [[streamClass alloc] initWithLiveSource:source];
    if (stream == nil) {
        [self finish];
        return NO;
    }
    __weak OmniWMLogStream *weakSelf = self;
    dispatch_queue_t queue = _queue;
    [stream setFilterPredicate:predicate];
    [stream setEventHandler:^(OSLogEventProxy *event) {
        if ([event userIdentifier] != getuid()) { return; }
        NSString *message = [[event composedMessage] copy];
        pid_t process = [event processIdentifier];
        dispatch_async(queue, ^{ [weakSelf deliver:message from:process]; });
    }];
    dispatch_block_t end = ^{ dispatch_async(queue, ^{ [weakSelf finish]; }); };
    [stream setDroppedEventHandler:end];
    [stream setInvalidationHandler:end];
    _stream = stream;
    [stream activate];
    return YES;
}

- (void)deliver:(NSString *)message from:(pid_t)process {
    if (_handler != nil && message != nil) { _handler(message, process); }
}

- (void)finish {
    void (^handler)(NSString *, pid_t) = _handler;
    [self close];
    if (handler != nil) { handler(nil, 0); }
}

- (void)close {
    _handler = nil;
    [_stream invalidate];
    _stream = nil;
}

- (void)invalidate {
    dispatch_async(_queue, ^{ [self close]; });
}

@end
