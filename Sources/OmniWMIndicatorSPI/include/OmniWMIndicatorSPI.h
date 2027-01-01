// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

NS_SWIFT_SENDABLE
@interface OmniWMLogStream : NSObject

- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithPredicate:(NSPredicate *)predicate
                            ready:(void (^NS_SWIFT_SENDABLE)(void))ready
                          handler:(void (^NS_SWIFT_SENDABLE)(NSString *_Nullable message, pid_t process))handler;
- (void)invalidate;

@end

NS_ASSUME_NONNULL_END
