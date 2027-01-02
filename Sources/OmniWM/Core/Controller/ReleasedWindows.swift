// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

struct ParkedWindow {
    let entry: WindowState
    let window: AXWindowRef
    let hidden: HiddenState?
    let revealFrame: CGRect?
    let parkedFrame: CGRect?
}

struct ReleasedWindows {
    struct Release {
        let number: UInt64
        let window: ParkedWindow
        var attempt: Task<Void, Never>?

        var token: WindowToken {
            window.entry.token
        }
    }

    static let attemptLimit: TimeInterval = 5

    var releases: [WindowToken: Release] = [:]
    private var lastNumber: UInt64 = 0
    var putBack: @MainActor (StopWindowTarget) async -> StopWindowOutcome = { target in
        await StopRecoveryOperations().restore(target, ProcessInfo.processInfo.systemUptime + attemptLimit)
    }

    mutating func add(_ window: ParkedWindow) {
        lastNumber &+= 1
        releases[window.entry.token] = Release(number: lastNumber, window: window)
    }

    mutating func finish(_ token: WindowToken, number: UInt64, isBack: Bool) {
        guard releases[token]?.number == number else { return }
        if isBack {
            releases[token] = nil
        } else {
            releases[token]?.attempt = nil
        }
    }

    mutating func stopReturning() -> [Release] {
        for token in releases.keys {
            releases[token]?.attempt?.cancel()
            releases[token]?.attempt = nil
        }
        return Array(releases.values)
    }

    mutating func forget(_ token: WindowToken) {
        guard !releases.isEmpty else { return }
        releases.removeValue(forKey: token)?.attempt?.cancel()
    }

    mutating func forget(windowId: Int) {
        guard !releases.isEmpty else { return }
        for token in releases.keys where token.windowId == windowId { forget(token) }
    }

    mutating func forget(_ pid: pid_t) {
        for token in releases.keys where token.pid == pid { forget(token) }
    }
}
