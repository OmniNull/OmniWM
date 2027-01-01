// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

extension AppAXContext {
    func finishExternalWindowWork() async throws {
        if let retryRaiseQueue {
            await withCheckedContinuation { continuation in
                retryRaiseQueue.async { continuation.resume() }
            }
        }
        guard let thread = axThread else { throw CancellationError() }
        try await thread.runInLoop { _ in () }
        await withCheckedContinuation { continuation in
            if let retryRaiseQueue {
                retryRaiseQueue.async { scheduleOnMainRunLoop { continuation.resume() } }
            } else {
                scheduleOnMainRunLoop { continuation.resume() }
            }
        }
        guard axThread === thread else { throw CancellationError() }
    }
}
